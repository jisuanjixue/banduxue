require "test_helper"

class AuthAndRoleSwitchingTest < ActionDispatch::IntegrationTest
  setup do
    @original_manager_phones = Rails.configuration.x.banduxue.initial_manager_phones.dup
    Rails.configuration.x.banduxue.initial_manager_phones = [ "13800000001" ]
  end

  teardown do
    Rails.configuration.x.banduxue.initial_manager_phones = @original_manager_phones
  end

  test "preset initial manager phone receives manager role and Variant A manager 4-tab navigation" do
    WechatGateway.adapter.register_phone_code(
      phone_code: "code_manager_1",
      phone_number: "13800000001"
    )

    post "/api/v1/auth/wechat_phone_login",
      params: { login_code: "wx_login_mgr", phone_code: "code_manager_1" },
      as: :json

    assert_response :ok
    assert json_body["token"].present?
    assert_equal [ "manager" ], json_body.dig("user", "available_roles")
    assert_equal "manager", json_body.dig("user", "active_role")
    assert_equal "138****0001", json_body.dig("user", "masked_phone")

    tab_labels = json_body.dig("workspace_navigation", "tabs").map { |t| t["label"] }
    assert_equal %w[督办看板 学员续期 试托线索 校区组织], tab_labels
  end

  test "preset initial manager phone with +86 prefix still resolves manager role" do
    WechatGateway.adapter.register_phone_code(
      phone_code: "code_manager_cn",
      phone_number: "+8613800000001"
    )

    post "/api/v1/auth/wechat_phone_login",
      params: { login_code: "wx_login_mgr_cn", phone_code: "code_manager_cn" },
      as: :json

    assert_response :ok
    assert_equal [ "manager" ], json_body.dig("user", "available_roles")
    assert_equal "13800000001", json_body.dig("user", "phone_number")
  end

  test "unrecognized phone defaults to guest perspective with zero bottom tabs" do
    WechatGateway.adapter.register_phone_code(
      phone_code: "code_guest_1",
      phone_number: "13912345678"
    )

    post "/api/v1/auth/wechat_phone_login",
      params: { login_code: "wx_login_guest", phone_code: "code_guest_1" },
      as: :json

    assert_response :ok
    assert_equal [ "guest" ], json_body.dig("user", "available_roles")
    assert_equal "guest", json_body.dig("user", "active_role")
    assert_equal [], json_body.dig("workspace_navigation", "tabs")
  end

  test "invalid wechat login or phone code returns 401 unauthorized" do
    post "/api/v1/auth/wechat_phone_login",
      params: { login_code: "invalid_code", phone_code: "invalid_phone" },
      as: :json

    assert_response :unauthorized
    assert_equal "wechat_auth_failed", json_body["code"]
    assert json_body["message"].present?
  end

  test "multi-role user switches active perspective and dynamically refreshes navigation" do
    user = User.create!(phone_number: "13800000002", display_name: "李老师")
    user.user_roles.create!(role: "manager", active: true)
    user.user_roles.create!(role: "tutor", active: true)
    user.user_roles.create!(role: "parent", active: true)

    WechatGateway.adapter.register_phone_code(
      phone_code: "code_multi_1",
      phone_number: "13800000002"
    )

    post "/api/v1/auth/wechat_phone_login",
      params: { login_code: "wx_login_multi", phone_code: "code_multi_1" },
      as: :json

    assert_response :ok
    token = json_body["token"]
    assert_equal %w[manager tutor parent], json_body.dig("user", "available_roles")
    assert_equal "manager", json_body.dig("user", "active_role")

    # Switch to tutor perspective
    patch "/api/v1/session/active_role",
      params: { active_role: "tutor" },
      headers: auth_headers(token),
      as: :json

    assert_response :ok
    assert_equal "tutor", json_body.dig("user", "active_role")
    tutor_tabs = json_body.dig("workspace_navigation", "tabs").map { |t| t["label"] }
    assert_equal %w[接校日报 班级作业 错题巩固 切换视角], tutor_tabs

    # Verify follow-up GET /api/v1/session persists the switched perspective
    get "/api/v1/session", headers: auth_headers(token)
    assert_response :ok
    assert_equal "tutor", json_body.dig("user", "active_role")

    # Switch to parent perspective via X-Http-Method-Override (WeChat wx.request protocol)
    post "/api/v1/session/active_role",
      params: { active_role: "parent" },
      headers: auth_headers(token).merge("X-Http-Method-Override" => "PATCH"),
      as: :json

    assert_response :ok
    assert_equal "parent", json_body.dig("user", "active_role")
    parent_tabs = json_body.dig("workspace_navigation", "tabs").map { |t| t["label"] }
    assert_equal %w[今日学情 错题档案 成长积分 家人与邀请], parent_tabs
  end

  test "switching to an unheld role is rejected with 403 forbidden" do
    WechatGateway.adapter.register_phone_code(
      phone_code: "code_guest_2",
      phone_number: "13988887777"
    )

    post "/api/v1/auth/wechat_phone_login",
      params: { login_code: "wx_login_g2", phone_code: "code_guest_2" },
      as: :json

    token = json_body["token"]

    patch "/api/v1/session/active_role",
      params: { active_role: "manager" },
      headers: auth_headers(token),
      as: :json

    assert_response :forbidden
    assert_equal "role_not_permitted", json_body["code"]

    get "/api/v1/session", headers: auth_headers(token)
    assert_response :ok
    assert_equal "guest", json_body.dig("user", "active_role")
  end
end
