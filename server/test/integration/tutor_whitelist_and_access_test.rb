require "test_helper"

class TutorWhitelistAndAccessTest < ActionDispatch::IntegrationTest
  setup do
    @manager = User.create!(phone_number: "13800002000", display_name: "王店长")
    @manager.user_roles.create!(role: User::MANAGER, active: true)
    @manager_token = login_as_phone("13800002000")

    @campus_a = Campus.create!(name: "实验小学南门总校", address: "文教路 88 号", contact_phone: "13800002000")
    @campus_b = Campus.create!(name: "实验小学东门分校", address: "学府街 12 号", contact_phone: "13800002099")
    @group_a1 = @campus_a.care_groups.create!(name: "低年级一组", grade_band_description: "1-2年级习惯养成")
    @group_a2 = @campus_a.care_groups.create!(name: "中高年级一组", grade_band_description: "3-6年级错题巩固")
    @group_b1 = @campus_b.care_groups.create!(name: "分校一组", grade_band_description: "1-6年级混龄")
  end

  test "whitelisted tutor logs in, receives tutor role, reads campus and care group, and loses access when deactivated" do
    # Manager whitelists a new tutor phone
    post "/api/v1/manager/tutor_assignments",
      params: {
        tutor_name: "周辅导老师",
        phone_number: "13800002001",
        campus_id: @campus_a.id,
        care_group_id: @group_a1.id
      },
      headers: auth_headers(@manager_token),
      as: :json

    assert_response :created
    assignment_id = json_body.dig("tutor_assignment", "id")
    assert_equal true, json_body.dig("tutor_assignment", "active")
    assert_equal "周辅导老师", json_body.dig("tutor_assignment", "tutor_name")
    assert_equal @group_a1.id, json_body.dig("tutor_assignment", "care_group_id")

    # Whitelisted phone logs in via WeChat phone auth -> automatically gets tutor role
    WechatGateway.adapter.register_phone_code(phone_code: "code_zhou", phone_number: "13800002001")
    post "/api/v1/auth/wechat_phone_login",
      params: { login_code: "wx_zhou", phone_code: "code_zhou" },
      as: :json
    assert_response :ok
    tutor_token = json_body["token"]
    assert_equal [ "tutor" ], json_body.dig("user", "available_roles")
    assert_equal "tutor", json_body.dig("user", "active_role")

    # Tutor reads assigned campus and care group basics
    get "/api/v1/tutor/organization", headers: auth_headers(tutor_token)
    assert_response :ok
    assert_equal 1, json_body["campuses"].size
    assert_equal "实验小学南门总校", json_body["campuses"].first["name"]
    assert_equal @group_a1.id, json_body["primary_care_group_id"]
    assert_equal 2, json_body["campuses"].first["care_groups"].size

    # Manager updates tutor's assigned care group to group_a2
    patch "/api/v1/manager/tutor_assignments/#{assignment_id}",
      params: { care_group_id: @group_a2.id },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal @group_a2.id, json_body.dig("tutor_assignment", "care_group_id")

    # Reject cross-campus care group mismatch
    patch "/api/v1/manager/tutor_assignments/#{assignment_id}",
      params: { care_group_id: @group_b1.id },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity

    # Manager deactivates tutor -> existing session is IMMEDIATELY blocked from tutor endpoints
    patch "/api/v1/manager/tutor_assignments/#{assignment_id}",
      params: { active: false },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal false, json_body.dig("tutor_assignment", "active")

    get "/api/v1/tutor/workspace", headers: auth_headers(tutor_token)
    assert_response :forbidden

    get "/api/v1/tutor/organization", headers: auth_headers(tutor_token)
    assert_response :forbidden

    # Re-login with deactivated phone falls back to guest
    post "/api/v1/auth/wechat_phone_login",
      params: { login_code: "wx_zhou_2", phone_code: "code_zhou" },
      as: :json
    assert_response :ok
    assert_equal [ "guest" ], json_body.dig("user", "available_roles")
    assert_equal "guest", json_body.dig("user", "active_role")
  end

  test "manager can whitelist own phone to also hold tutor perspective and switch into it" do
    post "/api/v1/manager/tutor_assignments",
      params: {
        tutor_name: "王店长",
        phone_number: "13800002000",
        campus_id: @campus_a.id,
        care_group_id: @group_a1.id
      },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :created

    get "/api/v1/session", headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal %w[manager tutor], json_body.dig("user", "available_roles")
    assert_equal true, json_body.dig("user", "can_switch_roles")

    patch "/api/v1/session/active_role",
      params: { active_role: "tutor" },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "tutor", json_body.dig("user", "active_role")

    get "/api/v1/tutor/organization", headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal @campus_a.id, json_body["campuses"].first["id"]
  end

  test "non-manager roles cannot list, create, or modify tutor whitelist" do
    tutor_user = User.create!(phone_number: "13800002005", display_name: "林老师")
    tutor_user.user_roles.create!(role: User::TUTOR, active: true)
    tutor_token = login_as_phone("13800002005")
    guest_token = login_as_phone("13900002006")

    [ tutor_token, guest_token ].each do |token|
      get "/api/v1/manager/tutor_assignments", headers: auth_headers(token)
      assert_response :forbidden

      post "/api/v1/manager/tutor_assignments",
        params: {
          tutor_name: "越权添加",
          phone_number: "13800002098",
          campus_id: @campus_a.id
        },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden
    end
  end
end
