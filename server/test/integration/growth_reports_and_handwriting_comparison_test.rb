require "test_helper"

class GrowthReportsAndHandwritingComparisonTest < ActionDispatch::IntegrationTest
  VALID_PNG = WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES

  test "weekly and monthly growth report drafts accurately aggregate metrics, auto-pair earliest and latest sent handwriting samples, support scheduled batch generation, and stay invisible to parents before human confirm_send" do
    fixture = setup_growth_fixture
    stu = fixture[:stu_grade3]
    today = Date.current

    # 1) Tutor triggers weekly GrowthReport draft generation
    post "/api/v1/staff/students/#{stu.id}/growth_reports",
      params: { period_type: "weekly", reference_date: today.iso8601 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    report = json_body["growth_report"]
    assert_equal "weekly", report["period_type"]
    assert_equal "ready_for_review", report["status"]
    assert_equal false, report["parent_visible"]
    assert report["ai_summary"].present?
    assert report["ai_advice"].present?

    stats = report["stats_snapshot"]
    assert_equal 3, stats["attendance_days"]
    assert_equal 35, stats["avg_daily_duration_minutes"]
    assert_equal 50, stats["previous_avg_daily_duration_minutes"]
    assert_equal(-15, stats["duration_delta_minutes"])
    assert_equal 2, stats["daily_duration_series"].size
    assert_equal 3, stats["new_mistakes_count"]
    assert_equal 2, stats["mastered_mistakes_count"]
    assert_equal 18, stats["earned_habit_points"]
    assert_equal 1, stats["unlocked_badges"].size
    assert_equal "高效专注小达人", stats.dig("unlocked_badges", 0, "name")

    # Auto-paired earliest baseline sample (today - 12d) & latest sample (today), excluding unsent draft photo
    assert_equal fixture[:hw_early].id, report.dig("early_handwriting", "photo_id")
    assert_equal (today - 12.days).iso8601, report.dig("early_handwriting", "report_date")
    assert_equal false, report.dig("early_handwriting", "storage_public")
    assert_equal fixture[:hw_latest].id, report.dig("latest_handwriting", "photo_id")
    assert_equal today.iso8601, report.dig("latest_handwriting", "report_date")

    # Handwriting sample library lists only the 3 sent handwriting samples (excludes unsent draft sample)
    assert_equal 3, json_body["handwriting_samples"].size
    sample_ids = json_body["handwriting_samples"].map { |s| s["photo_id"] }
    assert_includes sample_ids, fixture[:hw_early].id
    assert_includes sample_ids, fixture[:hw_mid].id
    assert_includes sample_ids, fixture[:hw_latest].id
    assert_not_includes sample_ids, fixture[:hw_unsent].id

    # Signed handwriting URLs download valid private PNGs
    get report.dig("early_handwriting", "signed_url")
    assert_response :ok
    assert_equal VALID_PNG, response.body.b

    # 2) HARD INVARIANT: Unsent draft sends 0 WeChat notifications and is completely invisible to bound parents
    assert_equal 0, WechatGateway.adapter.sent_template_messages.size

    get "/api/v1/parent/students/#{stu.id}/growth_reports",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal [], json_body["growth_reports"]

    get "/api/v1/parent/students/#{stu.id}/growth_reports/#{report['id']}",
      headers: auth_headers(fixture[:mom_token])
    assert_response :not_found

    # 3) Scheduled batch job generates monthly draft for in_care student ONLY (skips expired student) and never auto-sends
    GrowthReports::BatchGenerateJob.perform_now(period_type: "monthly", reference_date: today.iso8601)

    get "/api/v1/staff/students/#{stu.id}/growth_reports",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    period_types = json_body["growth_reports"].map { |r| r["period_type"] }
    assert_includes period_types, "weekly"
    assert_includes period_types, "monthly"
    assert json_body["growth_reports"].all? { |r| r["status"] == "ready_for_review" }
    assert_equal 0, GrowthReport.where(student_id: fixture[:stu_expired].id).count
    assert_equal 0, WechatGateway.adapter.sent_template_messages.size
  end

  test "tutor can swap handwriting samples, recover from 15s AI timeout via retry or standard template, confirm_send to notify bound parents, and expired students keep parent read-only history" do
    fixture = setup_growth_fixture
    stu = fixture[:stu_grade3]
    today = Date.current

    # 1) 15s AI timeout transitions GrowthReport draft to ai_fallback (still invisible to parents)
    AiGateway.adapter.simulate_timeout!(:compose_educational_content)
    post "/api/v1/staff/students/#{stu.id}/growth_reports",
      params: { period_type: "weekly", reference_date: today.iso8601 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    report_id = json_body.dig("growth_report", "id")
    assert_equal "ai_fallback", json_body.dig("growth_report", "status")
    assert_equal "timeout", json_body.dig("growth_report", "ai_fallback_reason")
    assert_equal 0, WechatGateway.adapter.sent_template_messages.size

    # 2) Apply standard template OR retry AI after transient timeout clears
    post "/api/v1/staff/students/#{stu.id}/growth_reports/#{report_id}/apply_template",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "ready_for_review", json_body.dig("growth_report", "status")
    assert_equal true, json_body.dig("growth_report", "used_standard_template")
    assert_includes json_body.dig("growth_report", "ai_summary"), "乐乐"

    AiGateway.adapter.reset_simulations!
    post "/api/v1/staff/students/#{stu.id}/growth_reports/#{report_id}/retry",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "ready_for_review", json_body.dig("growth_report", "status")
    assert_equal false, json_body.dig("growth_report", "used_standard_template")

    # 3) Tutor manually swaps left (early) handwriting sample to mid sample; unsent photo rejected
    patch "/api/v1/staff/students/#{stu.id}/growth_reports/#{report_id}",
      params: { early_handwriting_photo_id: fixture[:hw_unsent].id },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_handwriting_sample", json_body["code"]

    patch "/api/v1/staff/students/#{stu.id}/growth_reports/#{report_id}",
      params: {
        early_handwriting_photo_id: fixture[:hw_mid].id,
        ai_summary: "本周乐乐专注度与书写工整度双双进步，继续保持！"
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal fixture[:hw_mid].id, json_body.dig("growth_report", "early_handwriting", "photo_id")
    assert_equal (today - 3.days).iso8601, json_body.dig("growth_report", "early_handwriting", "report_date")

    # Unsafe text edit rejected by content moderation
    patch "/api/v1/staff/students/#{stu.id}/growth_reports/#{report_id}",
      params: { ai_summary: "违规代写保过广告总结" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # 4) Explicit human confirm_send transitions to sent and pushes WeChat template to BOTH bound parents (Mom & Dad)
    post "/api/v1/staff/students/#{stu.id}/growth_reports/#{report_id}/confirm_send",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "sent", json_body.dig("growth_report", "status")
    assert_equal true, json_body.dig("growth_report", "parent_visible")
    assert_equal "李老师", json_body.dig("growth_report", "sent_by_name")
    assert_equal 2, WechatGateway.adapter.sent_template_messages.size
    assert_includes WechatGateway.adapter.sent_template_messages.first[:page], "tab=growth"

    # Repeat confirm_send rejected
    post "/api/v1/staff/students/#{stu.id}/growth_reports/#{report_id}/confirm_send",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "growth_report_already_sent", json_body["code"]

    # 5) Bound parent sees sent growth report with signed left/right handwriting comparison photos
    get "/api/v1/parent/students/#{stu.id}/growth_reports",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_nil json_body["readonly_expired_notice"]
    assert_equal 1, json_body["growth_reports"].size
    parent_rep = json_body["growth_reports"].first
    assert_equal report_id, parent_rep["id"]
    assert_equal fixture[:hw_mid].id, parent_rep.dig("early_handwriting", "photo_id")
    assert_equal fixture[:hw_latest].id, parent_rep.dig("latest_handwriting", "photo_id")
    assert parent_rep.dig("early_handwriting", "signed_url").present?
    assert parent_rep.dig("latest_handwriting", "signed_url").present?

    get "/api/v1/parent/students/#{stu.id}/growth_reports/#{report_id}",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal report_id, json_body.dig("growth_report", "id")

    get parent_rep.dig("latest_handwriting", "signed_url")
    assert_response :ok
    assert_equal VALID_PNG, response.body.b

    # 6) Cross-campus Tutor B & unrelated Parent strictly blocked
    get "/api/v1/staff/students/#{stu.id}/growth_reports",
      headers: auth_headers(fixture[:tutor_b_token])
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    get "/api/v1/parent/students/#{stu.id}/growth_reports",
      headers: auth_headers(fixture[:other_parent_token])
    assert_response :forbidden
    assert_equal "student_access_denied", json_body["code"]

    # 7) Expired student: staff cannot generate new drafts, bound parent keeps full read-only history + warm notice
    stu.update!(care_expires_on: today - 2.days)

    post "/api/v1/staff/students/#{stu.id}/growth_reports",
      params: { period_type: "monthly", reference_date: today.iso8601 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]

    get "/api/v1/parent/students/#{stu.id}/growth_reports",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 1, json_body["growth_reports"].size
    assert_equal "温情留存只读模式", json_body.dig("readonly_expired_notice", "title")
    assert_equal "南门总校", json_body.dig("readonly_expired_notice", "campus_name")
  end

  test "enforces strict edge cases: attendance & unsent mistake isolation, handwriting pairing/duplication guards, fallback manual recovery, manager confirm_send, and batch month-end idempotency" do
    fixture = setup_growth_fixture
    stu = fixture[:stu_grade3]
    campus_a = fixture[:campus_a]
    tutor_a = User.find_by!(phone_number: "13800009411")
    today = Date.current

    # Attendance edge cases: add 1 arrived (counted), 1 pending (excluded), and 1 leave (excluded)
    AttendanceRecord.create!(
      student: stu, campus: campus_a, care_group: stu.care_group,
      attendance_date: today - 3.days, status: Attendance::DailyState::STATUS_ARRIVED,
      arrived_at: (today - 3.days).in_time_zone(Display::Formatting::TIME_ZONE).change(hour: 16, min: 40),
      operator_user: tutor_a
    )
    AttendanceRecord.create!(
      student: stu, campus: campus_a, care_group: stu.care_group,
      attendance_date: today - 5.days, status: Attendance::DailyState::STATUS_PENDING,
      operator_user: tutor_a
    )
    LeaveRequest.create!(
      student: stu, attendance_date: today - 1.day,
      reason: "家中有事请假", requested_by_user: User.find_by!(phone_number: "13800009421")
    )

    # Unsent DailyReport mistake MUST be excluded from GrowthReport stats
    unsent_daily = DailyReport.find_by!(student: stu, report_date: today + 1.day)
    MistakeRecord.create!(
      campus: campus_a, student: stu, daily_report: unsent_daily,
      recorded_date: today, grade: 3, subject: "数学",
      question_summary: "未发送日报草稿中的错题", knowledge_tags: [ "草稿错题" ],
      cause_diagnosis: "待确认", status: MistakeRecord::STATUS_MASTERED,
      status_updated_at: Time.current, status_updated_by_user: tutor_a,
      source: MistakeRecord::SOURCE_AI_VISION, created_by_user: tutor_a, updated_by_user: tutor_a
    )

    # Inverted single-bound period_start_on (> reference_date) raises invalid_period_range
    post "/api/v1/staff/students/#{stu.id}/growth_reports",
      params: { period_type: "weekly", period_start_on: (today + 5.days).iso8601, reference_date: today.iso8601 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_period_range", json_body["code"]

    # Historical period (ending today - 10d) only sees hw_early (1 sample <= period_end_on), NEVER leaks hw_mid/hw_latest
    post "/api/v1/staff/students/#{stu.id}/growth_reports",
      params: { period_type: "weekly", reference_date: (today - 10.days).iso8601 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :created
    hist_rep = json_body["growth_report"]
    assert_nil hist_rep["early_handwriting"]
    assert_equal fixture[:hw_early].id, hist_rep.dig("latest_handwriting", "photo_id")

    # Student with 0 handwriting samples produces nil left & right cleanly
    stu_no_hw = Student.create!(
      campus: campus_a, school_class: stu.school_class, care_group: stu.care_group,
      full_name: "林小航", nickname: "小航", grade: 3, care_expires_on: today + 25.days
    )
    other_stu_hw = create_handwriting_sample(
      student: stu_no_hw, report_date: today - 2.days,
      status: DailyReport::STATUS_SENT, operator: tutor_a, filename: "other_stu_hw.png"
    )
    stu_zero_hw = Student.create!(
      campus: campus_a, school_class: stu.school_class, care_group: stu.care_group,
      full_name: "赵小米", nickname: "小米", grade: 3, care_expires_on: today + 25.days
    )
    post "/api/v1/staff/students/#{stu_zero_hw.id}/growth_reports",
      params: { period_type: "weekly", reference_date: today.iso8601 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :created
    assert_nil json_body.dig("growth_report", "early_handwriting")
    assert_nil json_body.dig("growth_report", "latest_handwriting")

    # Manager triggers current-week draft under timeout -> ai_fallback -> test blank confirm_send, manual edit recovery, duplicate & cross-student sample guards
    AiGateway.adapter.simulate_timeout!(:compose_educational_content)
    post "/api/v1/staff/students/#{stu.id}/growth_reports",
      params: { period_type: "weekly", reference_date: today.iso8601 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :created
    rep_id = json_body.dig("growth_report", "id")
    # 3 departed + 1 arrived = 4 (pending & leave excluded); unsent daily report mistake excluded (3 new, 2 mastered)
    assert_equal 4, json_body.dig("growth_report", "stats_snapshot", "attendance_days")
    assert_equal 3, json_body.dig("growth_report", "stats_snapshot", "new_mistakes_count")
    assert_equal 2, json_body.dig("growth_report", "stats_snapshot", "mastered_mistakes_count")
    assert_equal "ai_fallback", json_body.dig("growth_report", "status")

    # Blank summary confirm_send rejected
    post "/api/v1/staff/students/#{stu.id}/growth_reports/#{rep_id}/confirm_send",
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "incomplete_growth_report", json_body["code"]

    # Swapping right slot to same photo as left slot rejected
    patch "/api/v1/staff/students/#{stu.id}/growth_reports/#{rep_id}",
      params: { latest_handwriting_photo_id: fixture[:hw_early].id },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "duplicate_handwriting_sample", json_body["code"]

    # Swapping right slot to another student's handwriting sample rejected
    patch "/api/v1/staff/students/#{stu.id}/growth_reports/#{rep_id}",
      params: { latest_handwriting_photo_id: other_stu_hw.id },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_handwriting_sample", json_body["code"]

    # Valid right-slot swap + manual text edit recovers from ai_fallback and clears fallback metadata
    patch "/api/v1/staff/students/#{stu.id}/growth_reports/#{rep_id}",
      params: {
        latest_handwriting_photo_id: fixture[:hw_mid].id,
        ai_summary: "店长人工润色：本周出勤稳定，书写工整进步显著。"
      },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    assert_equal "ready_for_review", json_body.dig("growth_report", "status")
    assert_nil json_body.dig("growth_report", "ai_fallback_reason")
    assert_nil json_body.dig("growth_report", "ai_fallback_message")
    assert_equal fixture[:hw_mid].id, json_body.dig("growth_report", "latest_handwriting", "photo_id")

    # Manager confirms send
    post "/api/v1/staff/students/#{stu.id}/growth_reports/#{rep_id}/confirm_send",
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    assert_equal "sent", json_body.dig("growth_report", "status")
    assert_equal "王店长", json_body.dig("growth_report", "sent_by_name")

    # BatchGenerateJob month-end guard skips non-month-end day (Dec 28) when no explicit reference_date is passed,
    # and repeat batch runs on same date are idempotent
    AiGateway.adapter.reset_simulations!
    travel_to Date.new(2026, 12, 28) do
      before_count = GrowthReport.where(period_type: "monthly").count
      GrowthReports::BatchGenerateJob.perform_now(period_type: "monthly")
      assert_equal before_count, GrowthReport.where(period_type: "monthly").count
    end

    first_run = GrowthReports::Publishing.batch_generate_scheduled!(period_type: "monthly", reference_date: today)
    assert first_run[:generated_count] >= 1
    second_run = GrowthReports::Publishing.batch_generate_scheduled!(period_type: "monthly", reference_date: today)
    assert_equal 0, second_run[:generated_count]
  end

  private

  def create_handwriting_sample(student:, report_date:, status:, operator:, filename:)
    report = DailyReport.find_or_create_by!(student: student, report_date: report_date) do |r|
      r.campus_id = student.campus_id
      r.care_group_id = student.care_group_id
      r.grade_band = DailyReport.grade_band_for(student.grade)
      r.status = status
      r.ai_highlight = "书写样本采集日"
      r.ai_detail = "认真完成每日作业"
      r.operator_user = operator
      r.sent_by_user = status == DailyReport::STATUS_SENT ? operator : nil
      r.sent_at = status == DailyReport::STATUS_SENT ? report_date.in_time_zone(Display::Formatting::TIME_ZONE).change(hour: 19) : nil
    end

    asset = MediaAsset.create!(
      uploaded_by: operator,
      owner_user: operator,
      student: student,
      campus_id: student.campus_id,
      category: "homework",
      moderation_status: "approved"
    )
    asset.file.attach(io: StringIO.new(VALID_PNG), filename: filename, content_type: "image/png")

    report.daily_report_photos.create!(
      media_asset: asset,
      is_handwriting_sample: true,
      contains_mistake: false,
      position: report.daily_report_photos.count + 1
    )
  end

  def setup_growth_fixture
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800008800")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800008809")

    class_g3 = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    group_a = campus_a.care_groups.create!(name: "综合辅导组", grade_band_description: "1-6年级")
    group_b = campus_b.care_groups.create!(name: "分校晚托组", grade_band_description: "1-6年级")

    manager = User.create!(phone_number: "13800009410", display_name: "王店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800009411", care_group: group_a
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800009412", care_group: group_b
    )
    tutor_a = User.find_by!(phone_number: "13800009411")

    today = Date.current
    stu_grade3 = Student.create!(
      campus: campus_a, school_class: class_g3, care_group: group_a,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: today + 20.days,
      habit_points_balance: 13, habit_points_total_earned: 18
    )
    stu_expired = Student.create!(
      campus: campus_a, school_class: class_g3, care_group: group_a,
      full_name: "周依依", nickname: "依依", grade: 3, care_expires_on: today - 3.days,
      lifecycle_status: Student::EXPIRED
    )

    mom = User.create!(phone_number: "13800009421", display_name: "乐乐妈妈", wechat_openid: "openid_mom_9421")
    mom.user_roles.create!(role: User::PARENT, active: true)
    dad = User.create!(phone_number: "13800009422", display_name: "乐乐爸爸", wechat_openid: "openid_dad_9422")
    dad.user_roles.create!(role: User::PARENT, active: true)
    other_parent = User.create!(phone_number: "13800009423", display_name: "无关家长", wechat_openid: "openid_other_9423")
    other_parent.user_roles.create!(role: User::PARENT, active: true)

    ParentStudentBinding.create!(student: stu_grade3, user: mom, relation_label: "妈妈", is_primary: true)
    ParentStudentBinding.create!(student: stu_grade3, user: dad, relation_label: "爸爸", is_primary: false)

    # Seed 3 attendance days in current week
    [ today - 4.days, today - 2.days, today ].each do |day|
      AttendanceRecord.create!(
        student: stu_grade3, campus: campus_a, care_group: group_a,
        attendance_date: day, status: "departed",
        arrived_at: day.in_time_zone(Display::Formatting::TIME_ZONE).change(hour: 16, min: 30),
        departed_at: day.in_time_zone(Display::Formatting::TIME_ZONE).change(hour: 19, min: 30),
        operator_user: tutor_a
      )
    end

    # Homework durations: prior week 50m; current week 40m + 30m => avg 35m (-15m improvement)
    StudentHomeworkTask.create!(
      campus: campus_a, student: stu_grade3, homework_date: today - 10.days,
      task_kind: StudentHomeworkTask::KIND_CUSTOM, subject: "数学", title: "上周计算",
      estimated_minutes: 45, status: StudentHomeworkTask::STATUS_COMPLETED, duration_minutes: 50,
      created_by_user: tutor_a, updated_by_user: tutor_a
    )
    StudentHomeworkTask.create!(
      campus: campus_a, student: stu_grade3, homework_date: today - 2.days,
      task_kind: StudentHomeworkTask::KIND_CUSTOM, subject: "数学", title: "本周计算",
      estimated_minutes: 35, status: StudentHomeworkTask::STATUS_COMPLETED, duration_minutes: 40,
      created_by_user: tutor_a, updated_by_user: tutor_a
    )
    StudentHomeworkTask.create!(
      campus: campus_a, student: stu_grade3, homework_date: today,
      task_kind: StudentHomeworkTask::KIND_CUSTOM, subject: "语文", title: "本周听写",
      estimated_minutes: 30, status: StudentHomeworkTask::STATUS_COMPLETED, duration_minutes: 30,
      created_by_user: tutor_a, updated_by_user: tutor_a
    )

    # Mistakes: 3 new this week, 2 mastered this week
    [
      [ today - 2.days, MistakeRecord::STATUS_MASTERED ],
      [ today - 1.day, MistakeRecord::STATUS_MASTERED ],
      [ today, MistakeRecord::STATUS_PENDING ]
    ].each_with_index do |(day, st), idx|
      MistakeRecord.create!(
        campus: campus_a, student: stu_grade3, recorded_date: day, grade: 3,
        subject: "数学", question_summary: "本周错题 #{idx + 1}",
        knowledge_tags: [ "三年级数学" ], cause_diagnosis: "进位漏加",
        status: st, status_updated_at: Time.current, status_updated_by_user: tutor_a,
        source: MistakeRecord::SOURCE_MANUAL, created_by_user: tutor_a, updated_by_user: tutor_a
      )
    end

    # Habit points (+10, +8, and -5 redemption) + 1 unlocked badge this week
    ledger1 = HabitPointLedger.create!(
      campus: campus_a, student: stu_grade3, entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
      points_delta: 10, balance_after: 10, title: "每日学情日报达标（高效完成+10）",
      operator_user: tutor_a
    )
    HabitPointLedger.create!(
      campus: campus_a, student: stu_grade3, entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
      points_delta: 8, balance_after: 18, title: "每日学情日报达标（书写工整+8）",
      operator_user: tutor_a
    )
    HabitPointLedger.create!(
      campus: campus_a, student: stu_grade3, entry_type: HabitPointLedger::TYPE_OFFLINE_REDEMPTION,
      points_delta: -5, balance_after: 13, title: "线下兑奖核销：橡皮", reward_name: "橡皮",
      operator_user: tutor_a
    )
    badge = campus_a.honor_badges.create!(name: "高效专注小达人", icon_key: "sparkles", required_total_points: 15)
    stu_grade3.student_badges.create!(
      campus: campus_a, honor_badge: badge,
      badge_name_snapshot: badge.name, badge_icon_key_snapshot: badge.icon_key,
      required_total_points_snapshot: badge.required_total_points,
      earned_total_points_at_unlock: 18, unlocked_on: today, unlocked_at: Time.current,
      source_ledger: ledger1
    )

    # Handwriting samples: 3 sent (early, mid, latest) + 1 unsent draft sample
    hw_early = create_handwriting_sample(student: stu_grade3, report_date: today - 12.days, status: DailyReport::STATUS_SENT, operator: tutor_a, filename: "hw_early.png")
    hw_mid = create_handwriting_sample(student: stu_grade3, report_date: today - 3.days, status: DailyReport::STATUS_SENT, operator: tutor_a, filename: "hw_mid.png")
    hw_latest = create_handwriting_sample(student: stu_grade3, report_date: today, status: DailyReport::STATUS_SENT, operator: tutor_a, filename: "hw_latest.png")
    hw_unsent = create_handwriting_sample(student: stu_grade3, report_date: today + 1.day, status: DailyReport::STATUS_COLLECTING, operator: tutor_a, filename: "hw_unsent.png")

    {
      campus_a: campus_a,
      stu_grade3: stu_grade3,
      stu_expired: stu_expired,
      hw_early: hw_early,
      hw_mid: hw_mid,
      hw_latest: hw_latest,
      hw_unsent: hw_unsent,
      manager_token: login_as_phone("13800009410"),
      tutor_a_token: login_as_phone("13800009411"),
      tutor_b_token: login_as_phone("13800009412"),
      mom_token: login_as_phone("13800009421"),
      dad_token: login_as_phone("13800009422"),
      other_parent_token: login_as_phone("13800009423")
    }
  end
end
