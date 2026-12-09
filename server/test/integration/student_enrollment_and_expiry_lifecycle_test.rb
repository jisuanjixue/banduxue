require "test_helper"

class StudentEnrollmentAndExpiryLifecycleTest < ActionDispatch::IntegrationTest
  setup do
    @manager = User.create!(phone_number: "13800003000", display_name: "王店长")
    @manager.user_roles.create!(role: User::MANAGER, active: true)
    @manager_token = login_as_phone("13800003000")

    @campus_a = Campus.create!(name: "实验小学南门总校", address: "文教路 88 号", contact_phone: "13800003000")
    @campus_b = Campus.create!(name: "实验小学东门分校", address: "学府街 12 号", contact_phone: "13800003099")

    @class_a1 = @campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    @class_a2 = @campus_a.school_classes.create!(school_name: "实验小学", grade: 1, class_number: 1)
    @class_b1 = @campus_b.school_classes.create!(school_name: "东门小学", grade: 4, class_number: 1)

    @group_a1 = @campus_a.care_groups.create!(name: "中高年级一组", grade_band_description: "3-6年级")
    @group_a2 = @campus_a.care_groups.create!(name: "低年级一组", grade_band_description: "1-2年级")
    @group_b1 = @campus_b.care_groups.create!(name: "分校一组", grade_band_description: "1-6年级")

    @tutor_assignment = Organization::TutorWhitelistManager.create!(
      campus: @campus_a,
      tutor_name: "李老师",
      phone_number: "13800003001",
      care_group: @group_a1
    )
    @tutor_token = login_as_phone("13800003001")

    @parent = User.create!(phone_number: "13800003002", display_name: "乐乐妈妈")
    @parent.user_roles.create!(role: User::PARENT, active: true)
    @parent_token = login_as_phone("13800003002")

    @guest_token = login_as_phone("13900003003")
  end

  test "manager creates, edits, filters students and rejects cross-campus or unsafe inputs" do
    today = Date.current

    post "/api/v1/manager/students",
      params: {
        campus_id: @campus_a.id,
        school_class_id: @class_a1.id,
        care_group_id: @group_a1.id,
        full_name: "陈乐乐",
        nickname: "乐乐",
        grade: 3,
        care_expires_on: (today + 20.days).iso8601
      },
      headers: auth_headers(@manager_token),
      as: :json

    assert_response :created
    student_id = json_body.dig("student", "id")
    assert_equal "in_care", json_body.dig("student", "lifecycle_status")
    assert_equal false, json_body.dig("student", "expiring_soon")
    assert_equal "实验小学3年级2班", json_body.dig("student", "school_class_name")

    # Cross-campus school_class mismatch returns 422 (never 500)
    post "/api/v1/manager/students",
      params: {
        campus_id: @campus_a.id,
        school_class_id: @class_b1.id,
        care_group_id: @group_a1.id,
        full_name: "跨校测试",
        nickname: "小跨",
        grade: 4,
        care_expires_on: (today + 10.days).iso8601
      },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity

    # Risky text is intercepted by WechatGateway before persisting
    assert_no_difference "Student.count" do
      post "/api/v1/manager/students",
        params: {
          campus_id: @campus_a.id,
          school_class_id: @class_a1.id,
          care_group_id: @group_a1.id,
          full_name: "违规代写测试",
          nickname: "小测",
          grade: 3,
          care_expires_on: (today + 10.days).iso8601
        },
        headers: auth_headers(@manager_token),
        as: :json
    end
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # Edit student nickname and care group
    patch "/api/v1/manager/students/#{student_id}",
      params: { nickname: "小乐乐", care_group_id: @group_a2.id },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "小乐乐", json_body.dig("student", "nickname")
    assert_equal @group_a2.id, json_body.dig("student", "care_group_id")

    # Filter by care_group_id, school_class_id, campus_id, lifecycle_status
    get "/api/v1/manager/students",
      params: { campus_id: @campus_a.id, care_group_id: @group_a2.id, lifecycle_status: "in_care" },
      headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal 1, json_body["students"].size
    assert_equal student_id, json_body["students"].first["id"]

    get "/api/v1/manager/students",
      params: { campus_id: @campus_a.id, care_group_id: @group_a1.id },
      headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal 0, json_body["students"].size
  end

  test "lifecycle transitions: overdue sweep expires in_care students, extending expiry recovers to in_care, archive locks status" do
    today = Date.current

    # Student created with future date -> in_care
    student = Student.create!(
      campus: @campus_a,
      school_class: @class_a1,
      care_group: @group_a1,
      full_name: "林浩宇",
      nickname: "浩宇",
      grade: 3,
      care_expires_on: today + 2.days,
      lifecycle_status: Student::IN_CARE
    )

    # Simulate expiry passing yesterday, then run daily expiry sweep job
    student.update_column(:care_expires_on, today - 1.day)
    Students::ExpirySweepJob.perform_now

    get "/api/v1/manager/students",
      params: { campus_id: @campus_a.id, lifecycle_status: "expired" },
      headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal 1, json_body["students"].size
    assert_equal "expired", json_body["students"].first["lifecycle_status"]

    # Extending expired student's care_expires_on via PATCH automatically recovers to in_care
    patch "/api/v1/manager/students/#{student.id}",
      params: { care_expires_on: (today + 30.days).iso8601 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "in_care", json_body.dig("student", "lifecycle_status")
    assert_equal (today + 30.days).iso8601, json_body.dig("student", "care_expires_on")

    # Expire again and verify one-tap POST /renew recovers to in_care with +30 days
    patch "/api/v1/manager/students/#{student.id}",
      params: { care_expires_on: (today - 2.days).iso8601 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "expired", json_body.dig("student", "lifecycle_status")

    post "/api/v1/manager/students/#{student.id}/renew",
      params: { extend_days: 30 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "in_care", json_body.dig("student", "lifecycle_status")
    assert_equal (today + 30.days).iso8601, json_body.dig("student", "care_expires_on")

    # Renew rejects past target dates so an in_care student is never expired via /renew
    post "/api/v1/manager/students/#{student.id}/renew",
      params: { care_expires_on: (today - 1.day).iso8601 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "in_care", student.reload.lifecycle_status

    # Archive student -> moves to archived and stays archived across sweep
    post "/api/v1/manager/students/#{student.id}/archive",
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "archived", json_body.dig("student", "lifecycle_status")

    Students::ExpirySweepJob.perform_now
    assert_equal "archived", student.reload.lifecycle_status
  end

  test "overdue in_care student is treated as expired in real time without firing UPDATE queries on read endpoints" do
    today = Date.current
    student = Student.create!(
      campus: @campus_a,
      school_class: @class_a1,
      care_group: @group_a1,
      full_name: "午夜过期生",
      nickname: "小午",
      grade: 3,
      care_expires_on: today + 1.day,
      lifecycle_status: Student::IN_CARE
    )
    ParentStudentBinding.create!(student: student, user: @parent, relation_label: "妈妈", is_primary: true)

    # Simulate midnight passing BEFORE the 00:05 ExpirySweepJob runs
    student.update_column(:care_expires_on, today - 1.day)

    student_updates = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql].to_s
      student_updates << sql if sql.match?(/\A\s*UPDATE\s+"students"/i)
    end

    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      get "/api/v1/manager/students",
        params: { campus_id: @campus_a.id, lifecycle_status: "expired" },
        headers: auth_headers(@manager_token)
      assert_response :ok
      assert_equal [ student.id ], json_body["students"].map { |s| s["id"] }
      assert_equal "expired", json_body["students"].first["lifecycle_status"]
      assert_equal 1, json_body.dig("summary", "expired_count")

      get "/api/v1/tutor/attendances", headers: auth_headers(@tutor_token)
      assert_response :ok
      assert_not_includes json_body["items"].map { |i| i["student_id"] }, student.id

      get "/api/v1/parent/students/#{student.id}/attendance", headers: auth_headers(@parent_token)
      assert_response :ok
      assert_equal "expired", json_body.dig("student", "lifecycle_status")
      assert_equal false, json_body["can_submit_leave"]
    end

    assert_empty student_updates, "Read-only GET endpoints must not fire UPDATE students queries"

    # Write guards also reject attendance and leave immediately before sweep runs
    post "/api/v1/tutor/attendances/check_in",
      params: { student_id: student.id },
      headers: auth_headers(@tutor_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]

    post "/api/v1/parent/students/#{student.id}/leave_requests",
      params: { reason: "尝试请假" },
      headers: auth_headers(@parent_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]
  end

  test "0 to 5 day expiring-soon alert accurately highlights in_care students for both manager and assigned tutor" do
    today = Date.current

    # Exactly 0 days left (expires today) -> ALERT
    due_today = Student.create!(
      campus: @campus_a, school_class: @class_a1, care_group: @group_a1,
      full_name: "周今天", nickname: "今天", grade: 3, care_expires_on: today
    )
    # Exactly 5 days left -> ALERT
    due_in_5 = Student.create!(
      campus: @campus_a, school_class: @class_a1, care_group: @group_a1,
      full_name: "吴五天", nickname: "五天", grade: 3, care_expires_on: today + 5.days
    )
    # 6 days left -> NOT in 0..5 alert window
    Student.create!(
      campus: @campus_a, school_class: @class_a1, care_group: @group_a1,
      full_name: "郑六天", nickname: "六天", grade: 3, care_expires_on: today + 6.days
    )
    # Already expired (-1 day) -> NOT in_care alert
    Student.create!(
      campus: @campus_a, school_class: @class_a1, care_group: @group_a1,
      full_name: "钱已过期", nickname: "过期", grade: 3, care_expires_on: today - 1.day
    )
    # Archived with 2 days left -> NOT in_care alert
    Student.create!(
      campus: @campus_a, school_class: @class_a1, care_group: @group_a1,
      full_name: "孙归档", nickname: "归档", grade: 3, care_expires_on: today + 2.days,
      lifecycle_status: Student::ARCHIVED, archived_at: Time.current
    )
    # Different care group in same campus with 3 days left -> manager sees it, tutor assigned only to group_a1 alert list focuses on group_a1
    other_group_due = Student.create!(
      campus: @campus_a, school_class: @class_a2, care_group: @group_a2,
      full_name: "李二组", nickname: "二组", grade: 1, care_expires_on: today + 3.days
    )
    # Unassigned campus B student -> tutor must NOT see campus B students at all
    Student.create!(
      campus: @campus_b, school_class: @class_b1, care_group: @group_b1,
      full_name: "分校学员", nickname: "分校", grade: 4, care_expires_on: today + 2.days
    )

    # Manager sees campus A 0..5 day alerts (due_today, due_in_5, other_group_due)
    get "/api/v1/manager/students",
      params: { campus_id: @campus_a.id, expiring_soon: "true" },
      headers: auth_headers(@manager_token)
    assert_response :ok
    manager_alert_ids = json_body["students"].map { |s| s["id"] }.sort
    assert_equal [ due_today.id, due_in_5.id, other_group_due.id ].sort, manager_alert_ids
    assert_equal 3, json_body.dig("summary", "expiring_soon_count")

    # Tutor sees campus A students (not campus B!) and expiring_soon_students for assigned group_a1
    get "/api/v1/tutor/students", headers: auth_headers(@tutor_token)
    assert_response :ok
    tutor_campus_ids = json_body["students"].map { |s| s["campus_id"] }.uniq
    assert_equal [ @campus_a.id ], tutor_campus_ids

    tutor_alert_ids = json_body["expiring_soon_students"].map { |s| s["id"] }.sort
    assert_equal [ due_today.id, due_in_5.id ].sort, tutor_alert_ids

    # Lead tutor with care_group_id=nil on TutorAssignment still receives alerts for their lead CareGroup only
    lead_assignment = Organization::TutorWhitelistManager.create!(
      campus: @campus_a,
      tutor_name: "陈主教",
      phone_number: "13800003088",
      care_group: nil
    )
    @group_a2.update!(lead_tutor_user: lead_assignment.user)
    lead_token = login_as_phone("13800003088")

    get "/api/v1/tutor/students", headers: auth_headers(lead_token)
    assert_response :ok
    assert_equal [ other_group_due.id ], json_body["expiring_soon_students"].map { |s| s["id"] }
  end

  test "only manager can create, edit, renew, or archive students while tutor can only read campus students" do
    student = Student.create!(
      campus: @campus_a,
      school_class: @class_a1,
      care_group: @group_a1,
      full_name: "王小明",
      nickname: "小明",
      grade: 2,
      care_expires_on: Date.current + 15.days
    )

    # Tutor can read assigned campus students
    get "/api/v1/tutor/students", headers: auth_headers(@tutor_token)
    assert_response :ok
    assert_equal 1, json_body["students"].size

    # Parent and guest cannot access tutor students endpoint
    [ @parent_token, @guest_token ].each do |token|
      get "/api/v1/tutor/students", headers: auth_headers(token)
      assert_response :forbidden
    end

    # Tutor, parent, and guest are all blocked from manager student mutations
    [ @tutor_token, @parent_token, @guest_token ].each do |token|
      post "/api/v1/manager/students",
        params: {
          campus_id: @campus_a.id,
          school_class_id: @class_a1.id,
          care_group_id: @group_a1.id,
          full_name: "越权建档",
          nickname: "越权",
          grade: 2,
          care_expires_on: (Date.current + 10.days).iso8601
        },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden

      patch "/api/v1/manager/students/#{student.id}",
        params: { care_expires_on: (Date.current + 90.days).iso8601 },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden

      post "/api/v1/manager/students/#{student.id}/renew",
        params: { extend_days: 30 },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden

      post "/api/v1/manager/students/#{student.id}/archive",
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden
    end
  end
end
