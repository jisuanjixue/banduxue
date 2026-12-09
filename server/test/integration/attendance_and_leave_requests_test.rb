require "test_helper"

class AttendanceAndLeaveRequestsTest < ActionDispatch::IntegrationTest
  setup do
    @campus_a = Campus.create!(
      name: "实验小学南门总校",
      address: "文教路 88 号",
      contact_phone: "13800001001",
      status: "open"
    )
    @campus_b = Campus.create!(
      name: "东湖分校",
      address: "东湖路 66 号",
      contact_phone: "13800001002",
      status: "open"
    )

    @class_a = @campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    @class_b = @campus_b.school_classes.create!(school_name: "东湖小学", grade: 2, class_number: 1)

    @group_mid = @campus_a.care_groups.create!(name: "中高年级提效组", grade_band_description: "3-6年级")
    @group_low = @campus_a.care_groups.create!(name: "低年级习惯组", grade_band_description: "1-2年级")
    @group_other_campus = @campus_b.care_groups.create!(name: "东湖一班组", grade_band_description: "1-3年级")

    @tutor_mid_assignment = Organization::TutorWhitelistManager.create!(
      campus: @campus_a,
      tutor_name: "李辅导老师",
      phone_number: "13800002001",
      care_group: @group_mid
    )
    @tutor_mid_user = @tutor_mid_assignment.user

    @tutor_low_assignment = Organization::TutorWhitelistManager.create!(
      campus: @campus_a,
      tutor_name: "赵辅导老师",
      phone_number: "13800002002",
      care_group: @group_low
    )
    @tutor_low_user = @tutor_low_assignment.user

    @tutor_other_campus_assignment = Organization::TutorWhitelistManager.create!(
      campus: @campus_b,
      tutor_name: "孙分校老师",
      phone_number: "13800002003",
      care_group: @group_other_campus
    )
    @tutor_other_campus_user = @tutor_other_campus_assignment.user

    @student_lele = Student.create!(
      campus: @campus_a,
      school_class: @class_a,
      care_group: @group_mid,
      full_name: "陈乐乐",
      nickname: "乐乐",
      grade: 3,
      care_expires_on: Date.current + 15.days
    )
    @student_haoyu = Student.create!(
      campus: @campus_a,
      school_class: @class_a,
      care_group: @group_mid,
      full_name: "林浩宇",
      nickname: "浩宇",
      grade: 3,
      care_expires_on: Date.current + 3.days
    )
    @student_expired = Student.create!(
      campus: @campus_a,
      school_class: @class_a,
      care_group: @group_mid,
      full_name: "周依依",
      nickname: "依依",
      grade: 3,
      care_expires_on: Date.current - 2.days
    )
    @student_archived = Student.create!(
      campus: @campus_a,
      school_class: @class_a,
      care_group: @group_mid,
      full_name: "吴归档",
      nickname: "小归",
      grade: 3,
      care_expires_on: Date.current + 10.days
    )
    @student_archived.archive!

    @student_low_group = Student.create!(
      campus: @campus_a,
      school_class: @class_a,
      care_group: @group_low,
      full_name: "王豆豆",
      nickname: "豆豆",
      grade: 1,
      care_expires_on: Date.current + 20.days
    )
    @student_other_campus = Student.create!(
      campus: @campus_b,
      school_class: @class_b,
      care_group: @group_other_campus,
      full_name: "张分校",
      nickname: "小东",
      grade: 2,
      care_expires_on: Date.current + 20.days
    )

    @mom_token = login_as_phone("13800003001")
    @mom_user = User.find_by!(phone_number: "13800003001")
    @mom_user.update!(display_name: "乐乐妈妈")

    @dad_token = login_as_phone("13800003002")
    @dad_user = User.find_by!(phone_number: "13800003002")
    @dad_user.update!(display_name: "乐乐爸爸")

    @stranger_parent_token = login_as_phone("13800003099")
    @stranger_parent = User.find_by!(phone_number: "13800003099")

    bind_parent!(@student_lele, @mom_user, relation_label: "妈妈", primary: true)
    bind_parent!(@student_lele, @dad_user, relation_label: "爸爸", primary: false)
    bind_parent!(@student_haoyu, @mom_user, relation_label: "阿姨", primary: true)
    bind_parent!(@student_expired, @mom_user, relation_label: "妈妈", primary: true)
    bind_parent!(@student_archived, @mom_user, relation_label: "妈妈", primary: true)
    bind_parent!(@student_low_group, @dad_user, relation_label: "爸爸", primary: true)
    bind_parent!(@student_other_campus, @stranger_parent, relation_label: "妈妈", primary: true)

    @tutor_mid_token = login_as_phone("13800002001")
    @tutor_low_token = login_as_phone("13800002002")
  end

  test "bound parent submits moderated leave request for in_care student and cancels before arrival" do
    # Unbound parent is strictly blocked (cross-family guard)
    get "/api/v1/parent/students/#{@student_lele.id}/attendance",
      headers: auth_headers(@stranger_parent_token)
    assert_response :forbidden
    assert_equal "student_access_denied", json_body.fetch("code")

    post "/api/v1/parent/students/#{@student_lele.id}/leave_requests",
      params: { reason: "家庭聚餐请假" },
      headers: auth_headers(@stranger_parent_token),
      as: :json
    assert_response :forbidden

    # Unsafe leave reason rejected by WechatGateway content moderation (canonical code + details)
    post "/api/v1/parent/students/#{@student_lele.id}/leave_requests",
      params: { reason: "包含违规关键词的请假说明" },
      headers: auth_headers(@mom_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body.fetch("code")
    assert_equal "risky_content", json_body.dig("details", "label")

    # Expired and archived students cannot submit leave requests
    post "/api/v1/parent/students/#{@student_expired.id}/leave_requests",
      params: { reason: "今日有事请假" },
      headers: auth_headers(@mom_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body.fetch("code")

    post "/api/v1/parent/students/#{@student_archived.id}/leave_requests",
      params: { reason: "今日有事请假" },
      headers: auth_headers(@mom_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body.fetch("code")

    # Past date is rejected
    post "/api/v1/parent/students/#{@student_lele.id}/leave_requests",
      params: { attendance_date: (Date.current - 1.day).iso8601, reason: "昨天补请假" },
      headers: auth_headers(@mom_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_attendance_date", json_body.fetch("code")

    # Bound parent submits leave for today (default date)
    post "/api/v1/parent/students/#{@student_lele.id}/leave_requests",
      params: { reason: "今晚家庭聚餐，提前回家" },
      headers: auth_headers(@mom_token),
      as: :json
    assert_response :created
    leave_id = json_body.dig("leave_request", "id")
    assert_equal Date.current.iso8601, json_body.dig("leave_request", "attendance_date")
    assert_equal "今晚家庭聚餐，提前回家", json_body.dig("leave_request", "reason")
    assert_equal "leave", json_body.dig("attendance_summary", "status")
    assert_equal true, json_body.dig("attendance_summary", "can_cancel_leave")

    # Follow-up read reflects live leave state and timeline
    get "/api/v1/parent/students/#{@student_lele.id}/attendance",
      headers: auth_headers(@dad_token)
    assert_response :ok
    assert_equal "leave", json_body.fetch("status")
    assert_equal "今日已请假", json_body.fetch("status_label")
    assert_equal "今晚家庭聚餐，提前回家", json_body.dig("leave_request", "reason")
    assert_equal "leave_submitted", json_body.fetch("timeline").first.fetch("key")

    # Parent can also submit leave for a future date
    tomorrow = (Date.current + 1.day).iso8601
    post "/api/v1/parent/students/#{@student_lele.id}/leave_requests",
      params: { attendance_date: tomorrow, reason: "明日下午看牙医请假" },
      headers: auth_headers(@mom_token),
      as: :json
    assert_response :created
    assert_equal tomorrow, json_body.dig("leave_request", "attendance_date")

    # Parent cancels today's leave before tutor confirms arrival
    delete "/api/v1/parent/students/#{@student_lele.id}/leave_requests/#{leave_id}",
      headers: auth_headers(@mom_token)
    assert_response :ok
    assert_equal "cancelled", json_body.dig("leave_request", "status")
    assert_equal "pending", json_body.dig("attendance_summary", "status")
    assert_equal true, json_body.dig("attendance_summary", "can_submit_leave")
    assert_equal false, json_body.dig("attendance_summary", "can_cancel_leave")

    # Timeline preserves leave submission and cancellation trace
    get "/api/v1/parent/students/#{@student_lele.id}/attendance",
      headers: auth_headers(@mom_token)
    assert_response :ok
    assert_equal "pending", json_body.fetch("status")
    timeline_keys = json_body.fetch("timeline").map { |e| e.fetch("key") }
    assert_includes timeline_keys, "leave_submitted"
    assert_includes timeline_keys, "leave_cancelled"
  end

  test "tutor default roster excludes expired and archived, highlights leave, allows same-campus cross-group switch, and blocks cross-campus" do
    # Submit leave for Lele so roster highlights leave status with reason
    post "/api/v1/parent/students/#{@student_lele.id}/leave_requests",
      params: { reason: "感冒在家休息一天" },
      headers: auth_headers(@mom_token),
      as: :json
    assert_response :created

    # Tutor defaults to responsible care group (@group_mid)
    get "/api/v1/tutor/attendances", headers: auth_headers(@tutor_mid_token)
    assert_response :ok

    assert_equal @group_mid.id, json_body.dig("selected_care_group", "id")
    assert_equal true, json_body.dig("selected_care_group", "is_own_group")
    assert_equal false, json_body.dig("selected_care_group", "is_cross_group_cover")

    # Available care groups include both same-campus groups, never other campus
    available_ids = json_body.fetch("available_care_groups").map { |g| g.fetch("id") }
    assert_includes available_ids, @group_mid.id
    assert_includes available_ids, @group_low.id
    assert_not_includes available_ids, @group_other_campus.id

    # Only in_care students appear; expired and archived are strictly excluded
    item_ids = json_body.fetch("items").map { |i| i.fetch("student_id") }
    assert_equal [ @student_lele.id, @student_haoyu.id ].sort, item_ids.sort
    assert_not_includes item_ids, @student_expired.id
    assert_not_includes item_ids, @student_archived.id

    lele_item = json_body.fetch("items").find { |i| i["student_id"] == @student_lele.id }
    assert_equal "leave", lele_item["status"]
    assert_equal "今日已请假", lele_item["status_label"]
    assert_equal "感冒在家休息一天", lele_item["leave_reason"]

    haoyu_item = json_body.fetch("items").find { |i| i["student_id"] == @student_haoyu.id }
    assert_equal "pending", haoyu_item["status"]
    assert_equal "待接校", haoyu_item["status_label"]
    assert_equal true, haoyu_item["expiring_soon"]

    # Switch to another care group in the same campus (cross-group cover)
    get "/api/v1/tutor/attendances",
      params: { care_group_id: @group_low.id },
      headers: auth_headers(@tutor_mid_token)
    assert_response :ok
    assert_equal @group_low.id, json_body.dig("selected_care_group", "id")
    assert_equal false, json_body.dig("selected_care_group", "is_own_group")
    assert_equal true, json_body.dig("selected_care_group", "is_cross_group_cover")
    assert_equal [ @student_low_group.id ], json_body.fetch("items").map { |i| i["student_id"] }

    # Viewing or checking in across campuses is strictly forbidden (403)
    get "/api/v1/tutor/attendances",
      params: { care_group_id: @group_other_campus.id },
      headers: auth_headers(@tutor_mid_token)
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body.fetch("code")

    post "/api/v1/tutor/attendances/check_in",
      params: { student_id: @student_other_campus.id },
      headers: auth_headers(@tutor_mid_token),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body.fetch("code")

    # Checking in expired or archived students is strictly rejected (422)
    post "/api/v1/tutor/attendances/check_in",
      params: { student_id: @student_expired.id },
      headers: auth_headers(@tutor_mid_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body.fetch("code")

    post "/api/v1/tutor/attendances/check_in",
      params: { student_id: @student_archived.id },
      headers: auth_headers(@tutor_mid_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body.fetch("code")

    # Single check-in for student on active leave is rejected
    post "/api/v1/tutor/attendances/check_in",
      params: { student_id: @student_lele.id },
      headers: auth_headers(@tutor_mid_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_on_leave", json_body.fetch("code")
  end

  test "single check-in and check-out record cross-group operator, push WeChat notices to all bound parents, and lock parent leave" do
    # Cross-group covering tutor (@tutor_low_user) checks in Lele (who belongs to @group_mid)
    post "/api/v1/tutor/attendances/check_in",
      params: { student_id: @student_lele.id },
      headers: auth_headers(@tutor_low_token),
      as: :json
    assert_response :ok

    item = json_body.fetch("updated_items").first
    assert_equal "arrived", item["status"]
    assert_equal @tutor_low_user.id, item["arrived_by_user_id"]
    assert_equal "赵辅导老师", item["arrived_by_name"]
    assert_equal true, item["arrived_is_cross_group"]
    assert_equal @tutor_low_user.id, item["operator_user_id"]
    assert_includes item.dig("share_card", "title"), "乐乐"
    assert_includes item.dig("share_card", "path"), "student_id=#{@student_lele.id}"

    # Both bound parents (Mom + Dad) received arrival WeChat template messages
    sent_arrival = WechatGateway.adapter.sent_template_messages
    assert_equal 2, sent_arrival.size
    assert_equal [ @mom_user.wechat_openid, @dad_user.wechat_openid ].sort,
      sent_arrival.map { |m| m[:openid] }.sort
    assert sent_arrival.all? { |m| m.dig(:data, :status) == "已安全到校" }
    assert sent_arrival.all? { |m| m.dig(:data, :operator) == "赵辅导老师" }

    # Once arrived, parent cannot submit today's leave
    post "/api/v1/parent/students/#{@student_lele.id}/leave_requests",
      params: { reason: "临时想补请假" },
      headers: auth_headers(@mom_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "already_arrived", json_body.fetch("code")

    # Parent home reflects arrived state and timeline immediately
    get "/api/v1/parent/students/#{@student_lele.id}/attendance",
      headers: auth_headers(@mom_token)
    assert_response :ok
    assert_equal "arrived", json_body.fetch("status")
    assert_equal false, json_body.fetch("can_submit_leave")
    assert_equal "赵辅导老师", json_body.dig("attendance", "arrived_by_name")
    assert_equal true, json_body.dig("attendance", "arrived_is_cross_group")
    assert_equal [ "arrived" ], json_body.fetch("timeline").map { |e| e["key"] }

    # Own-group tutor checks out Lele
    post "/api/v1/tutor/attendances/check_out",
      params: { student_id: @student_lele.id },
      headers: auth_headers(@tutor_mid_token),
      as: :json
    assert_response :ok

    departed_item = json_body.fetch("updated_items").first
    assert_equal "departed", departed_item["status"]
    assert_equal @tutor_mid_user.id, departed_item["departed_by_user_id"]
    assert_equal "李辅导老师", departed_item["departed_by_name"]
    assert_equal false, departed_item["departed_is_cross_group"]
    assert_equal @tutor_mid_user.id, departed_item["operator_user_id"]

    # Both bound parents received departure template messages as well (2 arrival + 2 departure = 4 total)
    assert_equal 4, WechatGateway.adapter.sent_template_messages.size
    departure_msgs = WechatGateway.adapter.sent_template_messages.last(2)
    assert_equal [ @mom_user.wechat_openid, @dad_user.wechat_openid ].sort,
      departure_msgs.map { |m| m[:openid] }.sort
    assert departure_msgs.all? { |m| m.dig(:data, :status) == "已离校" }

    # Parent home timeline shows both arrived and departed chronologically
    get "/api/v1/parent/students/#{@student_lele.id}/attendance",
      headers: auth_headers(@dad_token)
    assert_response :ok
    assert_equal "departed", json_body.fetch("status")
    assert_equal [ "arrived", "departed" ], json_body.fetch("timeline").map { |e| e["key"] }
  end

  test "batch check-in skips leave students and batch check-out notifies all bound parents" do
    # Put Haoyu on leave, keep Lele and Doudou pending
    post "/api/v1/parent/students/#{@student_haoyu.id}/leave_requests",
      params: { reason: "家庭外出请假" },
      headers: auth_headers(@mom_token),
      as: :json
    assert_response :created

    # Single check-out before arrival is rejected
    post "/api/v1/tutor/attendances/check_out",
      params: { student_id: @student_lele.id },
      headers: auth_headers(@tutor_mid_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_attendance_transition", json_body.fetch("code")

    # Batch check-in for Lele, Haoyu (on leave), and Doudou (same campus cross-group)
    post "/api/v1/tutor/attendances/check_in",
      params: { student_ids: [ @student_lele.id, @student_haoyu.id, @student_low_group.id ] },
      headers: auth_headers(@tutor_mid_token),
      as: :json
    assert_response :ok

    assert_equal 2, json_body.fetch("updated_count")
    assert_equal [ @student_lele.id, @student_low_group.id ].sort,
      json_body.fetch("updated_items").map { |i| i["student_id"] }.sort
    assert_equal 1, json_body.fetch("skipped_items").size
    assert_equal @student_haoyu.id, json_body.fetch("skipped_items").first["student_id"]
    assert_equal "student_on_leave", json_body.fetch("skipped_items").first["code"]

    # Lele has 2 parents + Doudou has 1 parent => 3 arrival messages sent
    assert_equal 3, WechatGateway.adapter.sent_template_messages.size

    # Batch check-out for Lele, Haoyu (still on leave), and Doudou
    post "/api/v1/tutor/attendances/check_out",
      params: { student_ids: [ @student_lele.id, @student_haoyu.id, @student_low_group.id ] },
      headers: auth_headers(@tutor_mid_token),
      as: :json
    assert_response :ok

    assert_equal 2, json_body.fetch("updated_count")
    assert_equal 1, json_body.fetch("skipped_items").size
    assert_equal @student_haoyu.id, json_body.fetch("skipped_items").first["student_id"]
    # 3 arrival + 3 departure = 6 messages total
    assert_equal 6, WechatGateway.adapter.sent_template_messages.size
  end

  test "past leave cannot be cancelled, blank display names fall back safely, and single parent push error does not block other parents" do
    # Historical leave record cannot be cancelled retroactively
    past_date = Date.current - 1.day
    past_leave = @student_lele.leave_requests.create!(
      requested_by_user: @mom_user,
      attendance_date: past_date,
      reason: "昨日历史请假",
      status: LeaveRequest::ACTIVE
    )

    get "/api/v1/parent/students/#{@student_lele.id}/attendance",
      params: { date: past_date.iso8601 },
      headers: auth_headers(@mom_token)
    assert_response :ok
    assert_equal false, json_body.fetch("can_cancel_leave")

    delete "/api/v1/parent/students/#{@student_lele.id}/leave_requests/#{past_leave.id}",
      headers: auth_headers(@mom_token)
    assert_response :unprocessable_entity
    assert_equal "invalid_attendance_date", json_body.fetch("code")

    # Blank display_name falls back to role default instead of empty string
    @tutor_mid_user.update!(display_name: "")

    # Simulate one bound parent failing at WechatGateway while the other succeeds
    failing_openid = @mom_user.wechat_openid
    base_adapter = WechatGateway.adapter
    flaky_adapter = Class.new(WechatGateway::FakeAdapter) do
      define_method(:send_template_message) do |openid:, template_id:, data:, page: nil|
        if openid == failing_openid
          raise WechatGateway::Error, "user not subscribed to service account"
        end
        base_adapter.send_template_message(
          openid: openid,
          template_id: template_id,
          data: data,
          page: page
        )
      end
    end.new

    WechatGateway.adapter = flaky_adapter

    post "/api/v1/tutor/attendances/check_in",
      params: { student_id: @student_lele.id },
      headers: auth_headers(@tutor_mid_token),
      as: :json
    assert_response :ok

    item = json_body.fetch("updated_items").first
    assert_equal "辅导老师", item["arrived_by_name"]
    assert_includes item.dig("share_card", "summary"), "辅导老师"

    # Dad still received the arrival notice even though Mom's push raised WechatGateway::Error
    assert_equal 1, base_adapter.sent_template_messages.size
    assert_equal @dad_user.wechat_openid, base_adapter.sent_template_messages.first[:openid]
    assert_equal "辅导老师", base_adapter.sent_template_messages.first.dig(:data, :operator)
  end

  private

  def bind_parent!(student, user, relation_label:, primary:)
    user.user_roles.find_or_create_by!(role: User::PARENT) { |r| r.active = true }
    user.update!(active_role: User::PARENT) if user.active_role == User::GUEST
    ParentStudentBinding.create!(
      student: student,
      user: user,
      relation_label: relation_label,
      is_primary: primary
    )
  end
end
