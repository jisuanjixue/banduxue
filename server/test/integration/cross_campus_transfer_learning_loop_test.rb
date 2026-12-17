require "test_helper"

class CrossCampusTransferLearningLoopTest < ActionDispatch::IntegrationTest
  test "cross-campus transfer atomically migrates active review queue, L2 snapshots, dual-zone L3 profile, and unpublished guide cards while revoking source campus access and keeping historical stats" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 0) do
      fixture = setup_transfer_fixture(today: today)
      student = fixture[:student]
      campus_a = fixture[:campus_a]
      campus_b = fixture[:campus_b]

      # 1) Seed Campus A historical care day, DailyReport, HabitPoints, and L1/L2/L3 + GuideCard + PracticeSheet
      AttendanceRecord.create!(
        student: student,
        campus: campus_a,
        care_group: fixture[:group_a],
        attendance_date: today - 3.days,
        status: AttendanceRecord::DEPARTED,
        arrived_at: (today - 3.days).in_time_zone.change(hour: 16, min: 30),
        arrived_by_user: fixture[:tutor_a],
        departed_at: (today - 3.days).in_time_zone.change(hour: 20, min: 0),
        departed_by_user: fixture[:tutor_a]
      )
      hist_report = DailyReport.create!(
        campus: campus_a,
        student: student,
        care_group: fixture[:group_a],
        report_date: today - 3.days,
        grade_band: DailyReport::GRADE_BAND_UPPER,
        status: DailyReport::STATUS_SENT,
        ai_highlight: "在原校区积极订正计算错题",
        ai_detail: "完成语文与数学作业并核对进位步骤",
        ai_advice: "继续坚持打草稿习惯",
        operator_user: fixture[:tutor_a],
        sent_by_user: fixture[:tutor_a],
        sent_at: (today - 3.days).in_time_zone.change(hour: 19, min: 40)
      )
      HabitPointLedger.create!(
        campus: campus_a,
        student: student,
        daily_report: hist_report,
        operator_user: fixture[:tutor_a],
        entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
        points_delta: 5,
        balance_after: 5,
        title: "原校区晚托习惯加分"
      )

      # Historical mastered mistake remains attributed to Campus A
      mastered_a = MistakeRecord.create!(
        campus: campus_a,
        student: student,
        recorded_date: today - 10.days,
        grade: 4,
        subject: "语文",
        question_summary: "已通关历史古诗默写错题",
        knowledge_tags: [ "4年级语文", "古诗默写" ],
        cause_diagnosis: "形近字混淆",
        status: MistakeRecord::STATUS_MASTERED,
        review_stage: MistakeRecord::REVIEW_STAGE_MASTERED,
        mastery_evidence_count: 3,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor_a],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor_a],
        updated_by_user: fixture[:tutor_a]
      )

      # Active review-queue mistake (due today!) + pending mistake with unpublished draft GuideCard
      post "/api/v1/staff/students/#{student.id}/mistakes",
        params: {
          subject: "数学",
          knowledge_tags: [ "4年级数学", "三位数乘两位数" ],
          question_summary: "215 × 14 竖式错位",
          cause_diagnosis: "十位对齐习惯：未写进位标记",
          recorded_date: (today - 3.days).iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      review_mistake_id = json_body.dig("mistake", "id")

      patch "/api/v1/staff/students/#{student.id}/mistakes/#{review_mistake_id}/status",
        params: { status: "corrected_on_site" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      # Make it due today
      MistakeRecord.find(review_mistake_id).update!(next_review_on: today)

      post "/api/v1/staff/students/#{student.id}/mistakes",
        params: {
          subject: "数学",
          knowledge_tags: [ "4年级数学", "长方形面积" ],
          question_summary: "308 × 25 中间 0 漏乘",
          cause_diagnosis: "因数中间有 0 易漏",
          recorded_date: today.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      draft_mistake_id = json_body.dig("mistake", "id")

      post "/api/v1/staff/students/#{student.id}/mistakes/#{draft_mistake_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      draft_card_id = json_body.dig("guide_card", "id")

      # Generate PracticeSheet on Campus A ready for review settlement
      post "/api/v1/staff/students/#{student.id}/practice_sheets",
        params: { use_review_queue_defaults: true, question_count: 5, practice_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      sheet_id = json_body.dig("practice_sheet", "id")

      # Populate L3 Manual Notes Zone, Revisions, Feedback, and Weekly AI Zone
      original_notes = "做竖式题前必须先划草稿线，怕当众被批评，适合悄悄表扬字迹工整。"
      patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
        params: {
          manual_notes: original_notes,
          expected_lock_version: 0,
          change_reason: "原校区首周观察沉淀"
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal 1, json_body.dig("manual_zone", "lock_version")

      post "/api/v1/staff/students/#{student.id}/tutoring_profile/feedbacks",
        params: {
          insight_key: "obs_1",
          correction_note: "实际上草稿纸分栏后计算准确率明显提高",
          feedback_type: "inaccurate"
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created

      Memory::ProfileSynthesizer.refresh_student!(student_id: student.id, reference_date: today)

      # 2) Authorization boundaries before transfer: Tutor & single-campus Manager cannot transfer (403)
      transfer_params = {
        target_campus_id: campus_b.id,
        target_school_class_id: fixture[:class_b].id,
        target_care_group_id: fixture[:group_b].id,
        reason: "家庭搬迁转入星河分校"
      }

      post "/api/v1/manager/students/#{student.id}/transfer",
        params: transfer_params,
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :forbidden

      post "/api/v1/manager/students/#{student.id}/transfer",
        params: transfer_params,
        headers: auth_headers(fixture[:mgr_a_only_token]),
        as: :json
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      post "/api/v1/manager/students/#{student.id}/transfer",
        params: transfer_params,
        headers: auth_headers(fixture[:mgr_b_only_token]),
        as: :json
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      # 3) Dual-campus Manager (or Brand Owner) executes atomic cross-campus transfer!
      post "/api/v1/manager/students/#{student.id}/transfer",
        params: transfer_params,
        headers: auth_headers(fixture[:dual_mgr_token]),
        as: :json
      assert_response :ok
      assert_equal campus_b.id, json_body.dig("student", "campus_id")
      assert_equal campus_a.id, json_body.dig("transfer", "from_campus_id")
      assert_equal campus_b.id, json_body.dig("transfer", "to_campus_id")
      assert_equal 1, json_body.dig("transfer", "migrated_counts", "active_review_queue_count")
      assert_equal 1, json_body.dig("transfer", "migrated_counts", "l3_profiles_count")
      assert_operator json_body.dig("transfer", "migrated_counts", "l2_snapshots_count"), :>=, 1
      assert_operator json_body.dig("transfer", "migrated_counts", "unpublished_guide_cards_count"), :>=, 1

      # Database campus ownership assertions: active items & snapshots & L3 profile moved to Campus B;
      # historical mastered mistake, attendance, daily report & habit ledger stayed on Campus A.
      assert_equal campus_b.id, MistakeRecord.find(review_mistake_id).campus_id
      assert_equal campus_b.id, MistakeRecord.find(draft_mistake_id).campus_id
      assert_equal campus_b.id, MistakeGuideCard.find(draft_card_id).campus_id
      assert_equal campus_b.id, StudentTutoringProfile.find_by!(student_id: student.id).campus_id
      assert StudentKnowledgeSnapshot.where(student_id: student.id).all? { |s| s.campus_id == campus_b.id }

      assert_equal campus_a.id, mastered_a.reload.campus_id
      assert_equal campus_a.id, AttendanceRecord.find_by!(student_id: student.id).campus_id
      assert_equal campus_a.id, DailyReport.find_by!(student_id: student.id).campus_id
      assert_equal campus_a.id, HabitPointLedger.find_by!(student_id: student.id).campus_id

      # 4) Originating campus Tutor & single-campus Manager immediately lose access (403)!
      [ fixture[:tutor_a_token], fixture[:mgr_a_only_token] ].each do |source_token|
        get "/api/v1/staff/students/#{student.id}/tutoring_profile",
          headers: auth_headers(source_token)
        assert_response :forbidden
        assert_equal "campus_access_denied", json_body["code"]

        patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
          params: { manual_notes: "原校区越权修改", expected_lock_version: 1 },
          headers: auth_headers(source_token),
          as: :json
        assert_response :forbidden
        assert_equal "campus_access_denied", json_body["code"]

        get "/api/v1/staff/students/#{student.id}/learning_memory_audit",
          headers: auth_headers(source_token)
        assert_response :forbidden

        post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/settle_reviews",
          params: {
            failed_mistake_ids: [],
            idempotency_key: "source_campus_should_fail",
            review_date: today.iso8601
          },
          headers: auth_headers(source_token),
          as: :json
        assert_response :forbidden
      end

      # 5) Target campus Tutor immediately reads migrated Review Queue, L3 Dual-Zone Profile (with preserved
      # manual_notes & revisions), L1->L2->L3 audit chain, updates manual notes, and settles reviews!
      get "/api/v1/staff/review_queue",
        params: { date: today.iso8601, student_id: student.id },
        headers: auth_headers(fixture[:tutor_b_token])
      assert_response :ok
      assert_equal 1, json_body.dig("summary", "due_total_count")
      assert_equal review_mistake_id, json_body.dig("items", 0, "id")

      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_b_token])
      assert_response :ok
      assert_equal original_notes, json_body.dig("manual_zone", "manual_notes")
      assert_equal 1, json_body.dig("manual_zone", "lock_version")
      assert_equal 1, json_body.dig("manual_zone", "revisions").size
      assert_equal 1, json_body.dig("ai_zone", "feedbacks").size
      assert json_body.dig("ai_zone", "headline").present?

      get "/api/v1/staff/students/#{student.id}/learning_memory_audit",
        headers: auth_headers(fixture[:tutor_b_token])
      assert_response :ok
      assert_operator json_body.dig("l1_facts", "mistake_records").size, :>=, 2
      assert_operator json_body.dig("l1_facts", "daily_reports").size, :>=, 1
      assert_operator json_body.dig("l1_facts", "attendance_records").size, :>=, 1

      # Target campus Tutor appends a new manual note revision seamlessly
      patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
        params: {
          manual_notes: "#{original_notes}\n新校区第一周已衔接草稿分栏训练。",
          expected_lock_version: 1,
          change_reason: "新校区首日接手补充"
        },
        headers: auth_headers(fixture[:tutor_b_token]),
        as: :json
      assert_response :ok
      assert_equal 2, json_body.dig("manual_zone", "lock_version")
      assert_equal 2, json_body.dig("manual_zone", "revisions").size

      # Target campus Tutor settles the migrated review item on PracticeSheet -> advances stage 1 -> stage 2 (+7d)
      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/settle_reviews",
        params: {
          mistake_ids: [ review_mistake_id ],
          failed_mistake_ids: [],
          idempotency_key: "target_campus_settle_1",
          review_date: today.iso8601
        },
        headers: auth_headers(fixture[:tutor_b_token]),
        as: :json
      assert_response :ok
      assert_equal 1, json_body.dig("summary", "passed_count")
      assert_equal 2, MistakeRecord.find(review_mistake_id).review_stage
      assert_equal campus_b.id, MistakeReviewEvent.order(:id).last.campus_id

      # 6) Originating campus historical care-day supervision stats & financial ledgers remain intact
      get "/api/v1/manager/supervision_dashboard",
        params: { campus_id: campus_a.id, date: (today - 3.days).iso8601 },
        headers: auth_headers(fixture[:mgr_a_only_token])
      assert_response :ok
      assert_equal 1, json_body.dig("summary", "arrived_count")
      assert_equal 1, json_body.dig("summary", "sent_report_count")

      # 7) Same-campus transfer is rejected cleanly (422), while Brand Owner can transfer a student cleanly across campuses
      post "/api/v1/manager/students/#{student.id}/transfer",
        params: transfer_params,
        headers: auth_headers(fixture[:brand_owner_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "same_campus_transfer", json_body["code"]

      # Atomic rollback check on PATCH /manager/students/:id: changing campus alongside invalid blank nickname rolls back transfer
      patch "/api/v1/manager/students/#{student.id}",
        params: {
          campus_id: campus_a.id,
          school_class_id: fixture[:class_a].id,
          care_group_id: fixture[:group_a].id,
          nickname: ""
        },
        headers: auth_headers(fixture[:brand_owner_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal campus_b.id, student.reload.campus_id

      # Single-campus manager cannot bypass campus isolation via /manager/tutor_assignments or /manager/campuses
      post "/api/v1/manager/tutor_assignments",
        params: {
          campus_id: campus_b.id,
          tutor_name: "越权导师",
          phone_number: "13800160003"
        },
        headers: auth_headers(fixture[:mgr_a_only_token]),
        as: :json
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      patch "/api/v1/manager/campuses/#{campus_b.id}",
        params: { name: "越权修改分校名" },
        headers: auth_headers(fixture[:mgr_a_only_token]),
        as: :json
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      post "/api/v1/manager/students/#{student.id}/transfer",
        params: {
          target_campus_id: campus_a.id,
          target_school_class_id: fixture[:class_a].id,
          target_care_group_id: fixture[:group_a].id,
          reason: "品牌负责人统筹调回总校"
        },
        headers: auth_headers(fixture[:brand_owner_token]),
        as: :json
      assert_response :ok
      assert_equal campus_a.id, json_body.dig("student", "campus_id")
    end
  end

  private

  def setup_transfer_fixture(today: Date.current)
    campus_a = Campus.create!(name: "阳光总校", address: "学府路10号", contact_phone: "010-88881111")
    campus_b = Campus.create!(name: "星河分校", address: "科苑路20号", contact_phone: "010-88882222")

    class_a = SchoolClass.create!(campus: campus_a, school_name: "第一小学", grade: 4, class_number: 1)
    class_b = SchoolClass.create!(campus: campus_b, school_name: "星河小学", grade: 4, class_number: 3)

    group_a = CareGroup.create!(campus: campus_a, name: "阳光四年级晚托组")
    group_b = CareGroup.create!(campus: campus_b, name: "星河四年级晚托组")

    brand_owner = User.create!(phone_number: "13800160001", display_name: "品牌创始人", wechat_openid: "openid_bo_tr")
    brand_owner.user_roles.create!(role: User::MANAGER, active: true)

    dual_mgr = User.create!(phone_number: "13800160002", display_name: "区域店长", wechat_openid: "openid_dm_tr")
    dual_mgr.user_roles.create!(role: User::MANAGER, active: true)
    ManagerCampusAssignment.create!(user: dual_mgr, campus: campus_a, active: true)
    ManagerCampusAssignment.create!(user: dual_mgr, campus: campus_b, active: true)

    mgr_a_only = User.create!(phone_number: "13800160003", display_name: "阳光店长", wechat_openid: "openid_ma_tr")
    mgr_a_only.user_roles.create!(role: User::MANAGER, active: true)
    ManagerCampusAssignment.create!(user: mgr_a_only, campus: campus_a, active: true)

    mgr_b_only = User.create!(phone_number: "13800160004", display_name: "星河店长", wechat_openid: "openid_mb_tr")
    mgr_b_only.user_roles.create!(role: User::MANAGER, active: true)
    ManagerCampusAssignment.create!(user: mgr_b_only, campus: campus_b, active: true)

    tutor_a = User.create!(phone_number: "13800160005", display_name: "阳光李老师", wechat_openid: "openid_ta_tr")
    tutor_a.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor_a, campus: campus_a, care_group: group_a, tutor_name: "阳光李老师", phone_number: tutor_a.phone_number, active: true)
    group_a.update!(lead_tutor_user: tutor_a)

    tutor_b = User.create!(phone_number: "13800160006", display_name: "星河周老师", wechat_openid: "openid_tb_tr")
    tutor_b.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor_b, campus: campus_b, care_group: group_b, tutor_name: "星河周老师", phone_number: tutor_b.phone_number, active: true)
    group_b.update!(lead_tutor_user: tutor_b)

    student = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "林子墨",
      nickname: "墨墨",
      grade: 4,
      care_expires_on: today + 60.days
    )

    {
      campus_a: campus_a,
      campus_b: campus_b,
      class_a: class_a,
      class_b: class_b,
      group_a: group_a,
      group_b: group_b,
      student: student,
      tutor_a: tutor_a,
      tutor_b: tutor_b,
      brand_owner_token: login_as_phone(brand_owner.phone_number),
      dual_mgr_token: login_as_phone(dual_mgr.phone_number),
      mgr_a_only_token: login_as_phone(mgr_a_only.phone_number),
      mgr_b_only_token: login_as_phone(mgr_b_only.phone_number),
      tutor_a_token: login_as_phone(tutor_a.phone_number),
      tutor_b_token: login_as_phone(tutor_b.phone_number)
    }
  end
end
