require "test_helper"

class ManagerSupervisionDashboardTest < ActionDispatch::IntegrationTest
  setup do
    @today = Date.current

    # Create two campuses to verify "全部校区" aggregation vs single-campus switching
    @campus_a = Campus.create!(name: "总店校区", address: "南山区科技园路 18 号")
    @campus_b = Campus.create!(name: "东湖分校", address: "罗湖区东湖路 88 号")

    @class_a = SchoolClass.create!(campus: @campus_a, school_name: "南山实验小学", grade: 2, class_number: 3)
    @class_b = SchoolClass.create!(campus: @campus_b, school_name: "东湖小学", grade: 4, class_number: 1)

    # Manager, two tutors, one parent, and one guest
    @manager = User.create!(
      phone_number: "13900010001",
      display_name: "王店长",
      active_role: User::MANAGER
    )
    UserRole.create!(user: @manager, role: User::MANAGER, active: true)
    @tutor_a = User.create!(
      phone_number: "13900010002",
      display_name: "林老师",
      active_role: User::TUTOR
    )
    UserRole.create!(user: @tutor_a, role: User::TUTOR, active: true)
    @tutor_a_helper = User.create!(
      phone_number: "13900010003",
      display_name: "陈老师",
      active_role: User::TUTOR
    )
    UserRole.create!(user: @tutor_a_helper, role: User::TUTOR, active: true)
    @tutor_b = User.create!(
      phone_number: "13900010004",
      display_name: "周老师",
      active_role: User::TUTOR
    )
    UserRole.create!(user: @tutor_b, role: User::TUTOR, active: true)
    @parent_user = User.create!(
      phone_number: "13900010005",
      display_name: "林妈妈",
      active_role: User::PARENT
    )
    UserRole.create!(user: @parent_user, role: User::PARENT, active: true)
    @guest_user = User.create!(
      phone_number: "13900010006",
      display_name: "访客家长",
      active_role: User::GUEST
    )

    # Whitelist tutors on their respective campuses first so lead_tutor validation passes
    @assignment_a_lead = TutorAssignment.create!(
      campus: @campus_a, user: @tutor_a, tutor_name: "林老师", phone_number: @tutor_a.phone_number, active: true
    )
    @assignment_a_helper = TutorAssignment.create!(
      campus: @campus_a, user: @tutor_a_helper, tutor_name: "陈老师", phone_number: @tutor_a_helper.phone_number, active: true
    )
    @assignment_b_lead = TutorAssignment.create!(
      campus: @campus_b, user: @tutor_b, tutor_name: "周老师", phone_number: @tutor_b.phone_number, active: true
    )

    @group_a1 = CareGroup.create!(
      campus: @campus_a,
      name: "低年级一班晚托组",
      grade_band_description: "1-2年级",
      lead_tutor_user: @tutor_a
    )
    @group_a2 = CareGroup.create!(
      campus: @campus_a,
      name: "低年级二班晚托组",
      grade_band_description: "1-2年级"
    )
    @group_b1 = CareGroup.create!(
      campus: @campus_b,
      name: "高年级冲刺晚托组",
      grade_band_description: "3-6年级",
      lead_tutor_user: @tutor_b
    )

    @assignment_a_lead.update!(care_group: @group_a1)
    @assignment_a_helper.update!(care_group: @group_a1)
    @assignment_b_lead.update!(care_group: @group_b1)

    # Campus A, Group A1 (3 in-care students + 1 expired + 1 archived):
    # s1: arrived, report sent & parent read
    # s2: departed, report sent & parent unread
    # s3: arrived, report ai_fallback (unsent!)
    @s1 = create_student(@campus_a, @class_a, @group_a1, "林子墨", "墨墨", 2, @today + 30.days)
    @s2 = create_student(@campus_a, @class_a, @group_a1, "陈小雨", "小雨", 2, @today + 20.days)
    @s3 = create_student(@campus_a, @class_a, @group_a1, "张思源", "源源", 2, @today + 15.days)
    @s_expired = create_student(@campus_a, @class_a, @group_a1, "王到期", "期期", 2, @today - 2.days)
    @s_archived = create_student(@campus_a, @class_a, @group_a1, "李归档", "档档", 2, @today + 10.days)
    @s_archived.archive!

    # Campus A, Group A2 (2 in-care students):
    # s4: on active leave today
    # s5: pending (not yet arrived)
    @s4 = create_student(@campus_a, @class_a, @group_a2, "赵请假", "假假", 2, @today + 25.days)
    @s5 = create_student(@campus_a, @class_a, @group_a2, "钱待接", "钱钱", 2, @today + 25.days)

    # Campus B, Group B1 (1 in-care student):
    # s6: arrived, no daily report started yet (unsent!)
    @s6 = create_student(@campus_b, @class_b, @group_b1, "孙浩然", "浩浩", 4, @today + 40.days)

    # Bind parent to s1, s2, s3
    ParentStudentBinding.create!(student: @s1, user: @parent_user, relation_label: "妈妈", is_primary: true)
    ParentStudentBinding.create!(student: @s2, user: @parent_user, relation_label: "妈妈", is_primary: true)
    ParentStudentBinding.create!(student: @s3, user: @parent_user, relation_label: "妈妈", is_primary: true)

    # Attendance records & leaves for today
    AttendanceRecord.create!(
      campus: @campus_a, student: @s1, care_group: @group_a1, attendance_date: @today,
      status: AttendanceRecord::ARRIVED, arrived_at: Time.current - 2.hours,
      arrived_by_user: @tutor_a, operator_user: @tutor_a
    )
    AttendanceRecord.create!(
      campus: @campus_a, student: @s2, care_group: @group_a1, attendance_date: @today,
      status: AttendanceRecord::DEPARTED, arrived_at: Time.current - 3.hours, departed_at: Time.current - 20.minutes,
      arrived_by_user: @tutor_a, departed_by_user: @tutor_a, operator_user: @tutor_a
    )
    AttendanceRecord.create!(
      campus: @campus_a, student: @s3, care_group: @group_a1, attendance_date: @today,
      status: AttendanceRecord::ARRIVED, arrived_at: Time.current - 90.minutes,
      arrived_by_user: @tutor_a, operator_user: @tutor_a
    )
    LeaveRequest.create!(
      student: @s4, requested_by_user: @parent_user,
      attendance_date: @today, reason: "去医院看牙", status: LeaveRequest::ACTIVE
    )
    AttendanceRecord.create!(
      campus: @campus_b, student: @s6, care_group: @group_b1, attendance_date: @today,
      status: AttendanceRecord::ARRIVED, arrived_at: Time.current - 1.hour,
      arrived_by_user: @tutor_b, operator_user: @tutor_b
    )

    # Daily reports for today:
    # s1: sent + read by parent
    @report_s1 = DailyReport.create!(
      campus: @campus_a, student: @s1, care_group: @group_a1, report_date: @today,
      grade_band: DailyReport::GRADE_BAND_LOWER, status: DailyReport::STATUS_SENT,
      operator_user: @tutor_a, sent_by_user: @tutor_a, sent_at: Time.current - 40.minutes,
      ai_highlight: "今日书写工整", ai_detail: "语文数学全部完成", ai_advice: "睡前朗读 10 分钟",
      first_read_at: Time.current - 10.minutes, first_read_by_user: @parent_user, first_read_by_label: "妈妈"
    )
    # s2: sent + unread
    @report_s2 = DailyReport.create!(
      campus: @campus_a, student: @s2, care_group: @group_a1, report_date: @today,
      grade_band: DailyReport::GRADE_BAND_LOWER, status: DailyReport::STATUS_SENT,
      operator_user: @tutor_a, sent_by_user: @tutor_a, sent_at: Time.current - 30.minutes,
      ai_highlight: "口算全对", ai_detail: "完成今日全部作业", ai_advice: "复盘错题"
    )
    # s3: ai_fallback (unsent)
    @report_s3 = DailyReport.create!(
      campus: @campus_a, student: @s3, care_group: @group_a1, report_date: @today,
      grade_band: DailyReport::GRADE_BAND_LOWER, status: DailyReport::STATUS_AI_FALLBACK,
      operator_user: @tutor_a, ai_fallback_reason: "timeout", ai_fallback_message: "AI 超时"
    )

    @manager_token = login_as_phone(@manager.phone_number)
    @tutor_token = login_as_phone(@tutor_a.phone_number)
    @parent_token = login_as_phone(@parent_user.phone_number)
    @guest_token = login_as_phone(@guest_user.phone_number)
  end

  test "forbids non-manager roles and returns accurate all-campus and single-campus KPI summary" do
    { @tutor_token => "forbidden_role", @parent_token => "forbidden_role", @guest_token => "guest_access_denied" }.each do |token, expected_code|
      get "/api/v1/manager/supervision_dashboard", headers: auth_headers(token)
      assert_response :forbidden
      assert_equal expected_code, json_body["code"]
    end

    # All campuses ("全部校区"): 6 in-care students (s1..s6; excludes expired & archived)
    # Arrived (checked in today, incl. departed): s1, s2, s3, s6 => 4
    # In-campus (not yet departed): s1, s3, s6 => 3; Departed: s2 => 1
    # Leave: s4 => 1; Pending: s5 => 1
    # Reports: expected=4, sent=2 (s1, s2), unsent=2 (s3, s6), parent_read=1 (s1), unread=1 (s2)
    get "/api/v1/manager/supervision_dashboard", headers: auth_headers(@manager_token)
    assert_response :ok

    body = json_body
    assert_equal @today.iso8601, body["report_date"]
    assert_equal true, body["is_today"]
    assert_nil body["selected_campus_id"]
    assert_equal "全部校区", body["selected_campus_name"]
    assert_equal [ @campus_a.id, @campus_b.id ], body["campuses"].map { |c| c["id"] }

    summary = body["summary"]
    assert_equal 6, summary["total_in_care"]
    assert_equal 1, summary["pending_count"]
    assert_equal 1, summary["leave_count"]
    assert_equal 4, summary["arrived_count"]
    assert_equal 3, summary["in_campus_count"]
    assert_equal 1, summary["departed_count"]
    assert_equal 4, summary["expected_report_count"]
    assert_equal 2, summary["sent_report_count"]
    assert_equal 2, summary["unsent_report_count"]
    assert_equal 1, summary["parent_read_count"]
    assert_equal 1, summary["unread_report_count"]
    assert_equal 67, summary["attendance_rate_percent"]
    assert_equal 50, summary["report_send_rate_percent"]
    assert_equal 50, summary["parent_read_rate_percent"]

    # Switch to Campus B only: 1 in-care (s6), 1 arrived, 0 leave, 0 departed, 0/1 reports sent
    get "/api/v1/manager/supervision_dashboard",
      params: { campus_id: @campus_b.id },
      headers: auth_headers(@manager_token)
    assert_response :ok

    campus_b_body = json_body
    assert_equal @campus_b.id, campus_b_body["selected_campus_id"]
    assert_equal "东湖分校", campus_b_body["selected_campus_name"]
    assert_equal 1, campus_b_body.dig("summary", "total_in_care")
    assert_equal 1, campus_b_body.dig("summary", "arrived_count")
    assert_equal 0, campus_b_body.dig("summary", "sent_report_count")
    assert_equal 1, campus_b_body.dig("summary", "unsent_report_count")
    assert_equal 0, campus_b_body.dig("summary", "unread_report_count")
  end

  test "groups daily report progress by care group with lagging groups first and supports care_group_id filter" do
    get "/api/v1/manager/supervision_dashboard", headers: auth_headers(@manager_token)
    assert_response :ok

    groups = json_body["care_groups"]
    # Lagging groups first sorted by send rate ASC:
    # group_b1 (0/1 = 0%, lagging) -> group_a1 (2/3 = 67%, lagging) -> group_a2 (0 arrived, not lagging)
    assert_equal [ @group_b1.id, @group_a1.id, @group_a2.id ], groups.map { |g| g["care_group_id"] }

    group_b1_row = groups[0]
    assert_equal true, group_b1_row["is_lagging"]
    assert_equal 1, group_b1_row["expected_report_count"]
    assert_equal 0, group_b1_row["sent_report_count"]
    assert_equal 1, group_b1_row["unsent_report_count"]
    assert_equal 0, group_b1_row["report_send_rate_percent"]
    assert_equal "周老师", group_b1_row["responsible_tutor_names_label"]

    group_a1_row = groups[1]
    assert_equal true, group_a1_row["is_lagging"]
    assert_equal 3, group_a1_row["total_in_care"]
    assert_equal 3, group_a1_row["arrived_count"]
    assert_equal 1, group_a1_row["departed_count"]
    assert_equal 2, group_a1_row["sent_report_count"]
    assert_equal 1, group_a1_row["unsent_report_count"]
    assert_equal 67, group_a1_row["report_send_rate_percent"]
    assert_equal 1, group_a1_row["parent_read_count"]
    assert_equal 50, group_a1_row["parent_read_rate_percent"]
    assert_equal "林老师、陈老师", group_a1_row["responsible_tutor_names_label"]

    group_a2_row = groups[2]
    assert_equal false, group_a2_row["is_lagging"]
    assert_equal 2, group_a2_row["total_in_care"]
    assert_equal 1, group_a2_row["leave_count"]
    assert_equal 0, group_a2_row["arrived_count"]
    assert_equal "暂未指派老师", group_a2_row["responsible_tutor_names_label"]

    # Drill down to group_a1 only
    get "/api/v1/manager/supervision_dashboard",
      params: { campus_id: @campus_a.id, care_group_id: @group_a1.id },
      headers: auth_headers(@manager_token)
    assert_response :ok

    filtered = json_body
    assert_equal @group_a1.id, filtered["selected_care_group_id"]
    assert_equal 3, filtered.dig("summary", "total_in_care")
    assert_equal [ @s3.id ], filtered["unsent_arrived_students"].map { |item| item["student_id"] }
    assert_equal [ @s2.id ], filtered["unread_sent_reports"].map { |item| item["student_id"] }
  end

  test "lists unsent arrived students with draft status and tutors, and clears entry after manager proxy confirm_send" do
    get "/api/v1/manager/supervision_dashboard", headers: auth_headers(@manager_token)
    assert_response :ok

    unsent = json_body["unsent_arrived_students"]
    # s3 (ai_fallback) has highest priority, followed by s6 (not started)
    assert_equal [ @s3.id, @s6.id ], unsent.map { |item| item["student_id"] }

    s3_item = unsent[0]
    assert_equal "张思源", s3_item["full_name"]
    assert_equal "低年级一班晚托组", s3_item["care_group_name"]
    assert_equal "林老师、陈老师", s3_item["responsible_tutor_names_label"]
    assert_equal DailyReport::STATUS_AI_FALLBACK, s3_item["daily_report_status"]
    assert_equal "AI 超时·手动降级待发", s3_item["daily_report_status_label"]
    assert_equal true, s3_item["ai_fallback"]
    assert_equal true, s3_item["can_proxy_send"]

    s6_item = unsent[1]
    assert_nil s6_item["daily_report_id"]
    assert_nil s6_item["daily_report_status"]
    assert_equal "待采集日报", s6_item["daily_report_status_label"]
    assert_equal "周老师", s6_item["responsible_tutor_names_label"]

    # Manager directly previews s3's draft and applies standard template + confirms send
    get "/api/v1/staff/students/#{@s3.id}/daily_report",
      params: { date: @today.iso8601 },
      headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal DailyReport::STATUS_AI_FALLBACK, json_body.dig("daily_report", "status")

    post "/api/v1/staff/students/#{@s3.id}/daily_report/apply_template",
      params: { report_date: @today.iso8601 },
      as: :json,
      headers: auth_headers(@manager_token)
    assert_response :ok

    post "/api/v1/staff/students/#{@s3.id}/daily_report/confirm_send",
      params: {
        report_date: @today.iso8601,
        ai_highlight: "店长代审确认：今日坐姿端正，书写认真。",
        ai_detail: "语文生字与数学口算全部完成订正。",
        ai_advice: "回家睡前复习今日错字。"
      },
      as: :json,
      headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal DailyReport::STATUS_SENT, json_body.dig("daily_report", "status")

    # Reload supervision dashboard: s3 disappears from unsent and appears in unread
    get "/api/v1/manager/supervision_dashboard", headers: auth_headers(@manager_token)
    assert_response :ok

    refreshed = json_body
    assert_equal [ @s6.id ], refreshed["unsent_arrived_students"].map { |item| item["student_id"] }
    assert_equal 3, refreshed.dig("summary", "sent_report_count")
    assert_equal 1, refreshed.dig("summary", "unsent_report_count")
    assert_equal 75, refreshed.dig("summary", "report_send_rate_percent")
    assert_equal [ @s2.id, @s3.id ], refreshed["unread_sent_reports"].map { |item| item["student_id"] }
    s3_unread = refreshed["unread_sent_reports"].find { |item| item["student_id"] == @s3.id }
    assert_equal "王店长", s3_unread["sent_by_name"]
  end

  test "tracks unread sent reports and clears entry immediately once bound parent reads report" do
    get "/api/v1/manager/supervision_dashboard", headers: auth_headers(@manager_token)
    assert_response :ok

    unread = json_body["unread_sent_reports"]
    assert_equal [ @s2.id ], unread.map { |item| item["student_id"] }
    assert_equal "陈小雨", unread[0]["full_name"]
    assert_equal "林老师", unread[0]["sent_by_name"]
    assert_equal 1, unread[0]["bound_parent_count"]
    assert_equal true, unread[0]["has_bound_parents"]

    # Bound parent opens s2's sent daily report (records first_read_at)
    get "/api/v1/parent/students/#{@s2.id}/daily_reports/#{@report_s2.id}",
      headers: auth_headers(@parent_token)
    assert_response :ok
    assert json_body.dig("report", "first_read_at").present?

    # Reload supervision dashboard: unread list is now empty and read rate reaches 100%
    get "/api/v1/manager/supervision_dashboard", headers: auth_headers(@manager_token)
    assert_response :ok

    assert_equal [], json_body["unread_sent_reports"]
    assert_equal 2, json_body.dig("summary", "parent_read_count")
    assert_equal 0, json_body.dig("summary", "unread_report_count")
    assert_equal 100, json_body.dig("summary", "parent_read_rate_percent")
  end

  test "supports historical date supervision lookup and validates invalid date or campus parameters" do
    yesterday = @today - 1.day

    # Backdate s1 so it existed before yesterday (should count as pending yesterday),
    # while s2..s5 were enrolled today (must NOT inflate yesterday's total_in_care).
    @s1.update_column(:created_at, 3.days.ago)

    # Override lead tutor whitelist tutor_name to verify label reflects TutorAssignment#tutor_name
    @assignment_a_lead.update!(tutor_name: "林主教")

    # Create a student who was in-care yesterday (care_expires_on == yesterday) and expired today
    s_yesterday_exp = create_student(@campus_a, @class_a, @group_a1, "吴昨到", "昨昨", 2, yesterday)
    AttendanceRecord.create!(
      campus: @campus_a, student: s_yesterday_exp, care_group: @group_a1, attendance_date: yesterday,
      status: AttendanceRecord::DEPARTED, arrived_at: 1.day.ago - 3.hours, departed_at: 1.day.ago - 1.hour,
      arrived_by_user: @tutor_a, departed_by_user: @tutor_a, operator_user: @tutor_a
    )
    DailyReport.create!(
      campus: @campus_a, student: s_yesterday_exp, care_group: @group_a1, report_date: yesterday,
      grade_band: DailyReport::GRADE_BAND_LOWER, status: DailyReport::STATUS_SENT,
      operator_user: @tutor_a, sent_by_user: @tutor_a, sent_at: 1.day.ago,
      ai_highlight: "昨日专注", ai_detail: "昨日全部完成", ai_advice: "继续保持"
    )

    get "/api/v1/manager/supervision_dashboard",
      params: { date: yesterday.iso8601, campus_id: @campus_a.id },
      headers: auth_headers(@manager_token)
    assert_response :ok

    hist = json_body
    assert_equal yesterday.iso8601, hist["report_date"]
    assert_equal false, hist["is_today"]
    # Campus A yesterday: s1 (created 3 days ago, pending) + s_yesterday_exp (departed & report sent) = 2
    assert_equal 2, hist.dig("summary", "total_in_care")
    assert_equal 1, hist.dig("summary", "pending_count")
    assert_equal 1, hist.dig("summary", "arrived_count")
    assert_equal 1, hist.dig("summary", "departed_count")
    assert_equal 1, hist.dig("summary", "sent_report_count")
    assert_equal 0, hist.dig("summary", "unsent_report_count")
    assert_equal [ s_yesterday_exp.id ], hist["unread_sent_reports"].map { |r| r["student_id"] }
    assert_equal "林主教、陈老师", hist["unread_sent_reports"][0]["responsible_tutor_names_label"]

    # Invalid date returns 422
    get "/api/v1/manager/supervision_dashboard",
      params: { date: "not-a-date" },
      headers: auth_headers(@manager_token)
    assert_response :unprocessable_entity
    assert_equal "invalid_dashboard_date", json_body["code"]

    # Unknown campus returns 404
    get "/api/v1/manager/supervision_dashboard",
      params: { campus_id: 999_999 },
      headers: auth_headers(@manager_token)
    assert_response :not_found
    assert_equal "not_found", json_body["code"]
  end

  private

  def create_student(campus, school_class, care_group, full_name, nickname, grade, expires_on)
    Student.create!(
      campus: campus,
      school_class: school_class,
      care_group: care_group,
      full_name: full_name,
      nickname: nickname,
      grade: grade,
      care_expires_on: expires_on
    )
  end
end
