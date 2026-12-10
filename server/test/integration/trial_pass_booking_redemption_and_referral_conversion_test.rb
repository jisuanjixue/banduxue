require "test_helper"

class TrialPassBookingRedemptionAndReferralConversionTest < ActionDispatch::IntegrationTest
  test "guest claims electronic TrialPass with locked referral, duplicate-active guard, UGC moderation, and real-time manager alert" do
    fixture = setup_trial_pass_fixture
    ref_code = "rp#{fixture[:mom].id}s#{fixture[:stu_lele].id}"
    tomorrow = (Date.current + 1.day).iso8601

    # 1) Public guest landing exposes open campuses (excluding closed campus) and defaults to referrer campus
    get "/api/v1/guest/landing", params: { ref: ref_code }
    assert_response :ok
    campus_ids = json_body["campuses"].map { |c| c["id"] }
    assert_includes campus_ids, fixture[:campus_east].id
    assert_not_includes campus_ids, fixture[:campus_closed].id
    assert_equal fixture[:campus_east].id, json_body["default_campus_id"]
    assert_equal [], json_body["trial_passes"]

    # 2) Unauthenticated visitor cannot claim TrialPass
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "糖糖",
        school_name: "实验小学",
        grade: 3,
        campus_id: fixture[:campus_east].id,
        planned_visit_date: tomorrow
      },
      as: :json
    assert_response :unauthorized

    # 3) Non-guest roles (e.g. parent/manager) cannot use guest TrialPass claim endpoint
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "糖糖",
        school_name: "实验小学",
        grade: 3,
        campus_id: fixture[:campus_east].id,
        planned_visit_date: tomorrow
      },
      headers: auth_headers(fixture[:mom_token]),
      as: :json
    assert_response :forbidden
    assert_equal "forbidden_role", json_body["code"]

    # 4) Guest authorizes via WeChat phone login with referral_code
    guest_token = login_guest("13922223333", referral_code: ref_code)

    # 5) Content moderation blocks unsafe child_nickname / school_name
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "代写宝宝",
        school_name: "实验小学",
        grade: 3,
        campus_id: fixture[:campus_east].id,
        planned_visit_date: tomorrow
      },
      headers: auth_headers(guest_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # 6) Validation rejects past visit date, invalid grade, and closed campus
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "糖糖",
        school_name: "实验小学",
        grade: 3,
        campus_id: fixture[:campus_east].id,
        planned_visit_date: (Date.current - 1.day).iso8601
      },
      headers: auth_headers(guest_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_visit_date", json_body["code"]

    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "糖糖",
        school_name: "实验小学",
        grade: 3,
        campus_id: fixture[:campus_closed].id,
        planned_visit_date: tomorrow
      },
      headers: auth_headers(guest_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_campus", json_body["code"]

    # 7) Valid TrialPass claim succeeds, issues unique code, binds locked referrer, and notifies manager via WechatGateway
    WechatGateway.adapter.sent_template_messages.clear
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "糖糖",
        school_name: "实验小学",
        grade: 3,
        campus_id: fixture[:campus_east].id,
        planned_visit_date: tomorrow
      },
      headers: auth_headers(guest_token),
      as: :json
    assert_response :created
    pass = json_body["trial_pass"]
    assert_match(/\ATP[2-9A-HJ-NP-Z]{6}\z/, pass["code"])
    assert_equal "issued", pass["status"]
    assert_equal "已领取待到店", pass["status_label"]
    assert_equal "糖糖", pass["child_nickname"]
    assert_equal "实验小学", pass["school_name"]
    assert_equal 3, pass["grade"]
    assert_equal fixture[:campus_east].name, pass["campus_name"]
    assert_equal tomorrow, pass["planned_visit_date"]
    assert_equal "139****3333", pass["masked_phone"]
    assert_equal "乐乐妈妈", pass.dig("referrer", "referrer_display_name")
    assert_nil pass.dig("referrer", "parent_user_id")
    assert_nil pass.dig("referrer", "student_id")

    # Manager received real-time WeChat template booking alert linking to leads tab
    manager_alerts = WechatGateway.adapter.sent_template_messages.select { |m| m[:openid] == fixture[:manager].reload.wechat_openid }
    assert_equal 1, manager_alerts.size
    assert_equal "pages/workspace/index?tab=leads", manager_alerts.first[:page]
    assert_includes manager_alerts.first[:data][:thing1], "糖糖"
    assert_includes manager_alerts.first[:data][:character_string2], pass["code"]

    # 8) Duplicate active TrialPass for same guest phone + same child nickname (even with spaces) is rejected
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: " 糖 糖 ",
        school_name: "实验小学",
        grade: 3,
        campus_id: fixture[:campus_east].id,
        planned_visit_date: tomorrow
      },
      headers: auth_headers(guest_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "duplicate_active_trial_pass", json_body["code"]
    assert_equal pass["code"], json_body.dig("details", "existing_code")

    # 9) Claiming for a different child nickname under the same phone is allowed
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "果果",
        school_name: "实验小学",
        grade: 1,
        campus_id: fixture[:campus_east].id,
        planned_visit_date: tomorrow
      },
      headers: auth_headers(guest_token),
      as: :json
    assert_response :created
    assert_equal "果果", json_body.dig("trial_pass", "child_nickname")

    # 10) Both GET /api/v1/guest/trial_passes and GET /api/v1/guest/landing reflect the 2 claimed passes
    get "/api/v1/guest/trial_passes", headers: auth_headers(guest_token)
    assert_response :ok
    assert_equal 2, json_body["trial_passes"].size

    get "/api/v1/guest/landing", headers: auth_headers(guest_token)
    assert_response :ok
    assert_equal 2, json_body["trial_passes"].size
    assert_equal "果果", json_body["trial_passes"].first["child_nickname"]
  end

  test "parent generates referral share card, tracks masked progress, and manager redeems & converts TrialPass with expiry extension and HabitPoints rewards" do
    fixture = setup_trial_pass_fixture
    expected_ref_code = "rp#{fixture[:mom].id}s#{fixture[:stu_lele].id}"
    original_expiry = fixture[:stu_lele].care_expires_on
    tomorrow = (Date.current + 1.day).iso8601

    # 1) Bound parent fetches referral share card and empty referral ledger
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/referrals",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal true, json_body["can_share"]
    assert_equal expected_ref_code, json_body.dig("share_card", "referral_code")
    assert_equal "/pages/workspace/index?referral_code=#{expected_ref_code}", json_body.dig("share_card", "share_path")
    assert_includes json_body.dig("share_card", "share_title"), "乐乐"
    assert_equal 0, json_body.dig("summary", "total_count")
    assert_equal [], json_body["referrals"]

    # Unbound parent cannot access another student's referral tracker
    stranger_mom = User.create!(phone_number: "13800138999", display_name: "路人家长")
    stranger_mom.user_roles.create!(role: User::PARENT)
    stranger_token = login_as_phone(stranger_mom.phone_number)
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/referrals",
      headers: auth_headers(stranger_token)
    assert_response :forbidden

    # 2) Referred guest claims TrialPass #1; Organic guest claims TrialPass #2
    referred_guest_token = login_guest("13933334444", referral_code: expected_ref_code)
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "豆豆",
        school_name: "实验小学",
        grade: 3,
        campus_id: fixture[:campus_east].id,
        planned_visit_date: tomorrow
      },
      headers: auth_headers(referred_guest_token),
      as: :json
    assert_response :created
    referred_pass = json_body["trial_pass"]

    organic_guest_token = login_guest("13955556666")
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "小宇",
        school_name: "育才小学",
        grade: 4,
        campus_id: fixture[:campus_east].id,
        planned_visit_date: tomorrow
      },
      headers: auth_headers(organic_guest_token),
      as: :json
    assert_response :created
    organic_pass = json_body["trial_pass"]

    # 3) Parent sees referred pass immediately with MASKED phone (never full phone) in "issued" stage
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/referrals",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 1, json_body.dig("summary", "total_count")
    assert_equal 1, json_body.dig("summary", "issued_count")
    ref_item = json_body["referrals"].first
    assert_equal "豆豆", ref_item["child_nickname"]
    assert_equal "139****4444", ref_item["masked_phone"]
    assert_nil ref_item["phone_number"]
    assert_equal "issued", ref_item["status"]
    assert_equal 1, ref_item["progress_step"]

    # 4) Manager lists all TrialPasses with status filter and code lookup (non-manager gets 403)
    get "/api/v1/manager/trial_passes", headers: auth_headers(fixture[:mom_token])
    assert_response :forbidden

    get "/api/v1/manager/trial_passes",
      params: { status: "issued" },
      headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    assert_equal 2, json_body.dig("summary", "total_count")
    assert_equal 2, json_body.dig("summary", "issued_count")
    by_id = json_body["trial_passes"].index_by { |p| p["id"] }
    assert_equal "13933334444", by_id[referred_pass["id"]]["phone_number"]
    assert_equal "老家长推荐", by_id[referred_pass["id"]]["referral_source_label"]
    assert_equal "乐乐妈妈", by_id[referred_pass["id"]].dig("referrer", "display_label")
    assert_equal "自然到访", by_id[organic_pass["id"]]["referral_source_label"]
    assert_nil by_id[organic_pass["id"]]["referrer"]

    # 5) Cannot skip redemption and convert directly from issued
    post "/api/v1/manager/trial_passes/#{referred_pass['id']}/convert",
      params: { reward_extend_days: 7 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_trial_pass_transition", json_body["code"]

    # 6) Manager redeems referred pass by verification code (case-insensitive)
    post "/api/v1/manager/trial_passes/redeem_by_code",
      params: { code: referred_pass["code"].downcase },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    assert_equal "redeemed", json_body.dig("trial_pass", "status")
    assert_equal "已到店核销", json_body.dig("trial_pass", "status_label")
    assert json_body.dig("trial_pass", "redeemed_at").present?

    # Double redemption is rejected
    post "/api/v1/manager/trial_passes/#{referred_pass['id']}/redeem",
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_trial_pass_transition", json_body["code"]

    # 7) Manager confirms enrollment conversion with +7 days expiry extension AND +20 bonus HabitPoints
    WechatGateway.adapter.sent_template_messages.clear
    post "/api/v1/manager/trial_passes/#{referred_pass['id']}/convert",
      params: {
        reward_extend_days: 7,
        reward_habit_points: 20,
        reward_note: "正式报名秋季晚托，赠送乐乐顺延 7 天 + 20 习惯积分"
      },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    converted = json_body["trial_pass"]
    assert_equal "converted", converted["status"]
    assert_equal "已报名转化", converted["status_label"]
    assert_equal 7, converted["reward_extend_days"]
    assert_equal 20, converted["reward_habit_points"]
    assert_equal (original_expiry + 7.days).iso8601, converted["reward_student_expires_on_after"]
    assert_includes converted["reward_note"], "顺延 7 天"

    # Verify Student expiry extended AND HabitPoints + HonorBadge atomically unlocked at HTTP read seam
    fixture[:stu_lele].reload
    assert_equal original_expiry + 7.days, fixture[:stu_lele].care_expires_on
    assert_equal 20, fixture[:stu_lele].habit_points_balance
    assert_equal 20, fixture[:stu_lele].habit_points_total_earned

    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/habit_points",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 20, json_body["balance"]
    assert_equal "referral_reward", json_body["ledgers"].first["entry_type"]
    unlocked_badge = json_body["badges"].find { |b| b["name"] == "好朋友引荐星" }
    assert_equal true, unlocked_badge["unlocked"]

    # Referring parent received WeChat conversion reward notification
    mom_alerts = WechatGateway.adapter.sent_template_messages.select { |m| m[:openid] == fixture[:mom].reload.wechat_openid }
    assert_equal 1, mom_alerts.size
    assert_includes mom_alerts.first[:page], "tab=family"

    # Double conversion is rejected and does NOT double-award expiry days or points
    post "/api/v1/manager/trial_passes/#{referred_pass['id']}/convert",
      params: { reward_extend_days: 7, reward_habit_points: 20 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_trial_pass_transition", json_body["code"]
    assert_equal original_expiry + 7.days, fixture[:stu_lele].reload.care_expires_on
    assert_equal 20, fixture[:stu_lele].habit_points_balance

    # 8) Parent referral tracker reflects converted status + reward summary
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/referrals",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 1, json_body.dig("summary", "converted_count")
    assert_equal 7, json_body.dig("summary", "total_reward_days")
    assert_equal 20, json_body.dig("summary", "total_reward_points")
    assert_equal 3, json_body["referrals"].first["progress_step"]
    assert_includes json_body["referrals"].first["reward_note"], "顺延 7 天"

    # 9) Organic TrialPass redeemed by ID -> rejects non-zero referral reward -> converts cleanly with 0 reward
    post "/api/v1/manager/trial_passes/#{organic_pass['id']}/redeem",
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok

    post "/api/v1/manager/trial_passes/#{organic_pass['id']}/convert",
      params: { reward_extend_days: 7 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "no_referrer_for_reward", json_body["code"]

    post "/api/v1/manager/trial_passes/#{organic_pass['id']}/convert",
      params: { reward_extend_days: 0, reward_habit_points: 0, reward_note: "自然到访满意报名" },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    assert_equal "converted", json_body.dig("trial_pass", "status")
    assert_equal 0, json_body.dig("trial_pass", "reward_extend_days")

    # Manager status=converted filter returns both converted passes
    get "/api/v1/manager/trial_passes",
      params: { status: "converted" },
      headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    assert_equal 2, json_body["trial_passes"].size
    assert_equal 1, json_body.dig("summary", "referred_converted_count")
  end

  private

  def login_guest(phone, referral_code: nil)
    params = {
      login_code: "wx_guest_#{phone}",
      phone_code: "mock_phone:#{phone}"
    }
    params[:referral_code] = referral_code if referral_code.present?

    post "/api/v1/auth/wechat_phone_login", params: params, as: :json
    assert_response :ok
    json_body["token"]
  end

  def setup_trial_pass_fixture
    manager = User.create!(
      phone_number: "13800138910",
      display_name: "林店长",
      wechat_openid: "openid_manager_t16"
    )
    manager.user_roles.create!(role: User::MANAGER)
    manager_token = login_as_phone(manager.phone_number)

    campus_east = Campus.create!(
      name: "实验小学东门校区",
      address: "育才路88号",
      contact_phone: "020-88886666",
      status: "open"
    )
    campus_closed = Campus.create!(
      name: "停运旧校区",
      address: "旧街1号",
      contact_phone: "020-00000000",
      status: "closed"
    )

    school_class = SchoolClass.create!(
      campus: campus_east,
      school_name: "实验小学",
      grade: 3,
      class_number: 2
    )
    care_group = CareGroup.create!(
      campus: campus_east,
      name: "三年级A组",
      grade_band_description: "3-4年级"
    )

    # Seed an honor badge so bonus habit points on conversion can unlock it
    HonorBadge.create!(
      campus: campus_east,
      name: "好朋友引荐星",
      icon_key: "award",
      required_total_points: 20,
      description: "累计获得 20 习惯积分",
      active: true,
      position: 1
    )

    stu_lele = Student.create!(
      campus: campus_east,
      school_class: school_class,
      care_group: care_group,
      full_name: "张乐乐",
      nickname: "乐乐",
      grade: 3,
      care_expires_on: Date.current + 15.days,
      lifecycle_status: Student::IN_CARE
    )

    mom = User.create!(
      phone_number: "13800138920",
      display_name: "乐乐妈妈",
      wechat_openid: "openid_mom_t16"
    )
    mom.user_roles.create!(role: User::PARENT)
    ParentStudentBinding.create!(
      user: mom,
      student: stu_lele,
      relation_label: "妈妈",
      is_primary: true
    )
    mom_token = login_as_phone(mom.phone_number)

    {
      manager: manager,
      manager_token: manager_token,
      campus_east: campus_east,
      campus_closed: campus_closed,
      stu_lele: stu_lele,
      mom: mom,
      mom_token: mom_token
    }
  end
end
