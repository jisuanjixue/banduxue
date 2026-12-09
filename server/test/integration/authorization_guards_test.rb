require "test_helper"

class AuthorizationGuardsTest < ActionDispatch::IntegrationTest
  test "unauthenticated requests to protected endpoints return 401 unauthorized" do
    get "/api/v1/session"
    assert_response :unauthorized
    assert_equal "unauthenticated", json_body["code"]

    get "/api/v1/manager/workspace"
    assert_response :unauthorized

    get "/api/v1/tutor/workspace"
    assert_response :unauthorized

    get "/api/v1/parent/workspace"
    assert_response :unauthorized

    post "/api/v1/media_assets"
    assert_response :unauthorized
  end

  test "guest user can view guest workspace but is blocked from internal manager, tutor, and parent APIs" do
    token = login_as_phone("13900001111")

    get "/api/v1/guest/workspace", headers: auth_headers(token)
    assert_response :ok
    assert_equal "guest", json_body["role"]

    get "/api/v1/manager/workspace", headers: auth_headers(token)
    assert_response :forbidden
    assert_equal "guest_access_denied", json_body["code"]

    get "/api/v1/tutor/workspace", headers: auth_headers(token)
    assert_response :forbidden
    assert_equal "guest_access_denied", json_body["code"]

    get "/api/v1/parent/workspace", headers: auth_headers(token)
    assert_response :forbidden
    assert_equal "guest_access_denied", json_body["code"]
  end

  test "non-manager internal roles are rejected from manager workspace" do
    tutor = User.create!(phone_number: "13800002222", display_name: "陈辅导老师")
    tutor.user_roles.create!(role: "tutor", active: true)
    token = login_as_phone("13800002222")

    get "/api/v1/tutor/workspace", headers: auth_headers(token)
    assert_response :ok
    assert_equal "tutor", json_body["role"]

    get "/api/v1/manager/workspace", headers: auth_headers(token)
    assert_response :forbidden
    assert_equal "forbidden_role", json_body["code"]
  end

  test "multi-role user access follows currently active perspective and revoking session blocks reuse" do
    user = User.create!(phone_number: "13800003333", display_name: "王店长")
    user.user_roles.create!(role: "manager", active: true)
    user.user_roles.create!(role: "tutor", active: true)
    token = login_as_phone("13800003333")

    # Active perspective starts as manager
    get "/api/v1/manager/workspace", headers: auth_headers(token)
    assert_response :ok

    get "/api/v1/tutor/workspace", headers: auth_headers(token)
    assert_response :forbidden

    # Switch to tutor perspective -> tutor allowed, manager rejected until switched back
    patch "/api/v1/session/active_role",
      params: { active_role: "tutor" },
      headers: auth_headers(token),
      as: :json
    assert_response :ok

    get "/api/v1/tutor/workspace", headers: auth_headers(token)
    assert_response :ok

    get "/api/v1/manager/workspace", headers: auth_headers(token)
    assert_response :forbidden

    # Revoking session immediately invalidates the Bearer token
    delete "/api/v1/session", headers: auth_headers(token)
    assert_response :ok

    get "/api/v1/session", headers: auth_headers(token)
    assert_response :unauthorized
  end

  private

  def login_as_phone(phone_number)
    code = "code_#{phone_number}"
    WechatGateway.adapter.register_phone_code(phone_code: code, phone_number: phone_number)
    post "/api/v1/auth/wechat_phone_login",
      params: { login_code: "wx_#{phone_number}", phone_code: code },
      as: :json
    assert_response :ok
    json_body.fetch("token")
  end
end
