require "test_helper"

class ParentReadReceiptReactionsAndNextDayNoteTest < ActionDispatch::IntegrationTest
  test "first parent read receipt, idempotent quick reactions, moderated next-day note, and next-day tutor pinning with acknowledge" do
    fixture = setup_feedback_fixture
    yesterday = (Date.current - 1.day).iso8601
    today = Date.current.iso8601
    report = fixture[:yesterday_report]

    # 1) Before any parent opens the report, tutor roster shows daily_report_read: false
    get "/api/v1/tutor/attendances",
      params: { care_group_id: fixture[:group_a].id, date: yesterday },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    lele_yesterday = json_body["items"].find { |i| i["student_id"] == fixture[:stu_lele].id }
    assert_equal "sent", lele_yesterday["daily_report_status"]
    assert_equal false, lele_yesterday["daily_report_read"]

    # 2) Mom opens the sent report -> first_read_at and reader label ("乐乐妈妈") recorded atomically
    t_mom = Time.current.change(usec: 0)
    first_read_iso = nil
    travel_to(t_mom) do
      get "/api/v1/parent/students/#{fixture[:stu_lele].id}/daily_reports/#{report.id}",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      first_read_iso = json_body.dig("report", "first_read_at")
      assert first_read_iso.present?
      assert_equal "乐乐妈妈", json_body.dig("report", "first_read_by_label")
    end

    # Dad opens 10 minutes later -> first_read_at and first_read_by_label stay Mom's original read receipt
    travel_to(t_mom + 10.minutes) do
      get "/api/v1/parent/students/#{fixture[:stu_lele].id}/daily_reports/#{report.id}",
        headers: auth_headers(fixture[:dad_token])
      assert_response :ok
      assert_equal first_read_iso, json_body.dig("report", "first_read_at")
      assert_equal "乐乐妈妈", json_body.dig("report", "first_read_by_label")
    end

    # Tutor roster immediately reflects parent_read: true
    get "/api/v1/tutor/attendances",
      params: { care_group_id: fixture[:group_a].id, date: yesterday },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    lele_after_read = json_body["items"].find { |i| i["student_id"] == fixture[:stu_lele].id }
    assert_equal true, lele_after_read["daily_report_read"]
    assert_equal "乐乐妈妈", lele_after_read["daily_report_first_read_by_label"]

    # 3) Parent quick reaction (idempotent & preset-validated)
    post "/api/v1/parent/students/#{fixture[:stu_lele].id}/daily_reports/#{report.id}/reaction",
      params: { reaction: "随便乱填的反馈" },
      headers: auth_headers(fixture[:mom_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_reaction", json_body["code"]

    post "/api/v1/parent/students/#{fixture[:stu_lele].id}/daily_reports/#{report.id}/reaction",
      params: { reaction: "老师辛苦了" },
      headers: auth_headers(fixture[:mom_token]),
      as: :json
    assert_response :ok
    assert_equal "老师辛苦了", json_body.dig("report", "parent_reaction")
    assert_equal "乐乐妈妈", json_body.dig("report", "parent_reacted_by_label")

    # Switching reaction idempotently updates to the second preset and is visible to tutor
    post "/api/v1/parent/students/#{fixture[:stu_lele].id}/daily_reports/#{report.id}/reaction",
      params: { reaction: "已阅，回家配合巩固" },
      headers: auth_headers(fixture[:dad_token]),
      as: :json
    assert_response :ok
    assert_equal "已阅，回家配合巩固", json_body.dig("report", "parent_reaction")
    assert_equal "乐乐爸爸", json_body.dig("report", "parent_reacted_by_label")

    get "/api/v1/tutor/attendances",
      params: { care_group_id: fixture[:group_a].id, date: yesterday },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    lele_reacted = json_body["items"].find { |i| i["student_id"] == fixture[:stu_lele].id }
    assert_equal "已阅，回家配合巩固", lele_reacted["daily_report_reaction"]

    # 4) Next-Day Note content safety guard blocks risky text
    put "/api/v1/parent/students/#{fixture[:stu_lele].id}/daily_reports/#{report.id}/next_day_note",
      params: { next_day_note: "违规违法广告请代写" },
      headers: auth_headers(fixture[:mom_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # Valid Next-Day Note persists and automatically pins on TODAY's tutor roster AND homework board
    put "/api/v1/parent/students/#{fixture[:stu_lele].id}/daily_reports/#{report.id}/next_day_note",
      params: { next_day_note: "明天下午 5 点提前接走看牙，请先优先完成数学作业" },
      headers: auth_headers(fixture[:mom_token]),
      as: :json
    assert_response :ok
    assert_equal "明天下午 5 点提前接走看牙，请先优先完成数学作业", json_body.dig("report", "next_day_note")
    assert_equal "乐乐妈妈", json_body.dig("report", "next_day_note_by_label")

    # Check pinned note on TODAY's Tutor Attendance Roster
    get "/api/v1/tutor/attendances",
      params: { care_group_id: fixture[:group_a].id, date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    lele_today = json_body["items"].find { |i| i["student_id"] == fixture[:stu_lele].id }
    assert_equal report.id, lele_today.dig("pinned_next_day_note", "daily_report_id")
    assert_equal "明天下午 5 点提前接走看牙，请先优先完成数学作业", lele_today.dig("pinned_next_day_note", "content")
    assert_equal "乐乐妈妈", lele_today.dig("pinned_next_day_note", "submitted_by_label")
    assert_equal false, lele_today.dig("pinned_next_day_note", "acknowledged")

    # Check pinned note on TODAY's Tutor Student Homework Board
    get "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework",
      params: { date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal report.id, json_body.dig("pinned_next_day_note", "daily_report_id")
    assert_equal "明天下午 5 点提前接走看牙，请先优先完成数学作业", json_body.dig("pinned_next_day_note", "content")
    assert_equal false, json_body.dig("pinned_next_day_note", "acknowledged")

    # 5) Cross-campus Tutor B cannot acknowledge Campus A's note (403)
    post "/api/v1/staff/daily_reports/#{report.id}/acknowledge_next_day_note",
      headers: auth_headers(fixture[:tutor_b_token])
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    # Same-campus Tutor A acknowledges ("已知悉")
    post "/api/v1/staff/daily_reports/#{report.id}/acknowledge_next_day_note",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal true, json_body.dig("pinned_next_day_note", "acknowledged")
    assert_equal "李老师", json_body.dig("pinned_next_day_note", "acknowledged_by_name")

    # Follow-up read confirms acknowledged: true on roster and homework board
    get "/api/v1/tutor/attendances",
      params: { care_group_id: fixture[:group_a].id, date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    lele_ack = json_body["items"].find { |i| i["student_id"] == fixture[:stu_lele].id }
    assert_equal true, lele_ack.dig("pinned_next_day_note", "acknowledged")

    # 6) Unrelated parent & expired student write guards
    post "/api/v1/parent/students/#{fixture[:stu_lele].id}/daily_reports/#{report.id}/reaction",
      params: { reaction: "老师辛苦了" },
      headers: auth_headers(fixture[:other_parent_token]),
      as: :json
    assert_response :forbidden

    fixture[:stu_lele].update!(care_expires_on: Date.current - 1.day)
    put "/api/v1/parent/students/#{fixture[:stu_lele].id}/daily_reports/#{report.id}/next_day_note",
      params: { next_day_note: "已到期尝试修改叮嘱" },
      headers: auth_headers(fixture[:mom_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]
  end

  private

  def setup_feedback_fixture
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800007700")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800007709")

    class_a = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    group_a = campus_a.care_groups.create!(name: "中高年级组", grade_band_description: "3-6年级")
    group_b = campus_b.care_groups.create!(name: "分校组", grade_band_description: "1-6年级")

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800007711", care_group: group_a
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800007712", care_group: group_b
    )
    tutor_a = User.find_by!(phone_number: "13800007711")

    stu_lele = Student.create!(
      campus: campus_a, school_class: class_a, care_group: group_a,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 20.days
    )

    mom = User.create!(phone_number: "13800007721", display_name: "王女士")
    mom.user_roles.create!(role: User::PARENT, active: true)
    dad = User.create!(phone_number: "13800007722", display_name: "陈先生")
    dad.user_roles.create!(role: User::PARENT, active: true)
    other_parent = User.create!(phone_number: "13800007723", display_name: "无关家长")
    other_parent.user_roles.create!(role: User::PARENT, active: true)

    ParentStudentBinding.create!(student: stu_lele, user: mom, relation_label: "妈妈", is_primary: true)
    ParentStudentBinding.create!(student: stu_lele, user: dad, relation_label: "爸爸", is_primary: false)

    yesterday_report = DailyReport.create!(
      campus: campus_a,
      student: stu_lele,
      care_group: group_a,
      report_date: Date.current - 1.day,
      grade_band: DailyReport::GRADE_BAND_UPPER,
      status: DailyReport::STATUS_SENT,
      ai_highlight: "乐乐昨日专注度极佳，高效完成数学与语文作业。",
      ai_detail: "两位数乘法竖式进位已当场复盘订正过关。",
      ai_advice: "回家后可请乐乐复述一道今日收获最大的题目。",
      operator_user: tutor_a,
      sent_by_user: tutor_a,
      sent_at: 1.day.ago
    )

    {
      group_a: group_a,
      stu_lele: stu_lele,
      yesterday_report: yesterday_report,
      tutor_a_token: login_as_phone("13800007711"),
      tutor_b_token: login_as_phone("13800007712"),
      mom_token: login_as_phone("13800007721"),
      dad_token: login_as_phone("13800007722"),
      other_parent_token: login_as_phone("13800007723")
    }
  end
end
