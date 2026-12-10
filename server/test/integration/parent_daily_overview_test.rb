require "test_helper"

class ParentDailyOverviewTest < ActionDispatch::IntegrationTest
  setup do
    @today = Date.current
    @campus = Campus.create!(name: "总店校区", address: "南山区科技园路 18 号", contact_phone: "0755-88886666")
    @school_class = SchoolClass.create!(campus: @campus, school_name: "南山实验小学", grade: 2, class_number: 3)
    @tutor = User.create!(phone_number: "13900040001", display_name: "林老师", active_role: User::TUTOR)
    UserRole.create!(user: @tutor, role: User::TUTOR, active: true)
    TutorAssignment.create!(campus: @campus, user: @tutor, tutor_name: "林老师", phone_number: @tutor.phone_number, active: true)
    @care_group = CareGroup.create!(campus: @campus, name: "低年级一班晚托组", lead_tutor_user: @tutor)

    @parent = User.create!(phone_number: "13900040002", display_name: "墨墨妈妈", active_role: User::PARENT)
    UserRole.create!(user: @parent, role: User::PARENT, active: true)
    @other_parent = User.create!(phone_number: "13900040003", display_name: "陌生家长", active_role: User::PARENT)
    UserRole.create!(user: @other_parent, role: User::PARENT, active: true)

    @active_student = Student.create!(
      campus: @campus, school_class: @school_class, care_group: @care_group,
      full_name: "林子墨", nickname: "墨墨", grade: 2, care_expires_on: @today + 30.days
    )
    @expired_student = Student.create!(
      campus: @campus, school_class: @school_class, care_group: @care_group,
      full_name: "陈小雨", nickname: "小雨", grade: 2, care_expires_on: @today - 3.days
    )

    ParentStudentBinding.create!(student: @active_student, user: @parent, relation_label: "妈妈", is_primary: true)
    ParentStudentBinding.create!(student: @expired_student, user: @parent, relation_label: "妈妈", is_primary: true)

    AttendanceRecord.create!(
      campus: @campus, student: @active_student, care_group: @care_group, attendance_date: @today,
      status: AttendanceRecord::ARRIVED, arrived_at: Time.current - 2.hours,
      arrived_by_user: @tutor, operator_user: @tutor
    )
    @active_report = DailyReport.create!(
      campus: @campus, student: @active_student, care_group: @care_group, report_date: @today,
      grade_band: DailyReport::GRADE_BAND_LOWER, status: DailyReport::STATUS_SENT,
      operator_user: @tutor, sent_by_user: @tutor, sent_at: Time.current - 20.minutes,
      ai_highlight: "今日书写工整", ai_detail: "作业按时完成", ai_advice: "睡前阅读 10 分钟"
    )

    @historical_date = @today - 5.days
    AttendanceRecord.create!(
      campus: @campus, student: @expired_student, care_group: @care_group, attendance_date: @historical_date,
      status: AttendanceRecord::DEPARTED, arrived_at: 5.days.ago - 2.hours, departed_at: 5.days.ago,
      arrived_by_user: @tutor, departed_by_user: @tutor, operator_user: @tutor
    )
    @expired_report = DailyReport.create!(
      campus: @campus, student: @expired_student, care_group: @care_group, report_date: @historical_date,
      grade_band: DailyReport::GRADE_BAND_LOWER, status: DailyReport::STATUS_SENT,
      operator_user: @tutor, sent_by_user: @tutor, sent_at: 5.days.ago,
      ai_highlight: "历史高光表现", ai_detail: "历史完整辅导记录", ai_advice: "继续保持"
    )

    @parent_token = login_as_phone(@parent.phone_number)
    @other_parent_token = login_as_phone(@other_parent.phone_number)
  end

  test "returns synced attendance, sent report, and atomic first read receipt in one request for in-care student" do
    get "/api/v1/parent/students/#{@active_student.id}/daily_overview",
      headers: auth_headers(@parent_token)
    assert_response :ok

    body = json_body
    assert_equal @today.iso8601, body["resolved_date"]
    assert_equal false, body["auto_resolved_historical"]
    assert_nil body["readonly_expired_notice"]
    assert_equal AttendanceRecord::ARRIVED, body.dig("attendance_summary", "status")
    assert_equal @active_report.id, body.dig("report", "id")
    assert_equal true, body.dig("report", "parent_read")
    assert_equal "墨墨妈妈", body.dig("report", "first_read_by_label")
    assert_equal true, body.dig("report", "can_edit_next_day_note")
    assert_equal [ @active_report.id ], body["recent_reports"].map { |r| r["id"] }
  end

  test "auto-resolves expired student landing on today to latest historical report in one round-trip without writing read receipt" do
    get "/api/v1/parent/students/#{@expired_student.id}/daily_overview",
      params: { date: @today.iso8601 },
      headers: auth_headers(@parent_token)
    assert_response :ok

    body = json_body
    assert_equal @today.iso8601, body["requested_date"]
    assert_equal @historical_date.iso8601, body["resolved_date"]
    assert_equal true, body["auto_resolved_historical"]
    assert body["readonly_expired_notice"].present?
    assert_equal AttendanceRecord::DEPARTED, body.dig("attendance_summary", "status")
    assert_equal @historical_date.iso8601, body.dig("attendance_summary", "attendance_date")
    assert_equal @expired_report.id, body.dig("report", "id")
    assert_equal false, body.dig("report", "parent_read")
    assert_nil @expired_report.reload.first_read_at
    assert_equal false, body.dig("report", "can_edit_next_day_note")
  end

  test "forbids unbound parent and rejects invalid date format" do
    get "/api/v1/parent/students/#{@active_student.id}/daily_overview",
      headers: auth_headers(@other_parent_token)
    assert_response :forbidden
    assert_equal "student_access_denied", json_body["code"]

    get "/api/v1/parent/students/#{@active_student.id}/daily_overview",
      params: { date: "bad-date" },
      headers: auth_headers(@parent_token)
    assert_response :unprocessable_entity
    assert_equal "invalid_attendance_date", json_body["code"]
  end
end
