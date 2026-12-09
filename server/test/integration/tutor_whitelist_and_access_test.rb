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

    # Reject cross-campus care group mismatch and nonexistent care_group_id (422, never 500)
    patch "/api/v1/manager/tutor_assignments/#{assignment_id}",
      params: { care_group_id: @group_b1.id },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity

    patch "/api/v1/manager/tutor_assignments/#{assignment_id}",
      params: { care_group_id: 999999 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity

    # Assign tutor as lead of group_a2, then deactivate -> clears stale lead_tutor_user_id
    patch "/api/v1/manager/care_groups/#{@group_a2.id}",
      params: { lead_tutor_user_id: User.find_by!(phone_number: "13800002001").id },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok

    # Manager deactivates tutor -> existing session is IMMEDIATELY reconciled to guest in DB and blocked
    patch "/api/v1/manager/tutor_assignments/#{assignment_id}",
      params: { active: false },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal false, json_body.dig("tutor_assignment", "active")
    assert_nil @group_a2.reload.lead_tutor_user_id

    deactivated_user = User.find_by!(phone_number: "13800002001")
    assert_equal User::GUEST, deactivated_user.active_role
    assert_equal [ User::GUEST ], deactivated_user.user_sessions.active.pluck(:active_role)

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

  test "manager modifying whitelisted phone transfers tutor role to new phone and revokes old phone" do
    post "/api/v1/manager/tutor_assignments",
      params: {
        tutor_name: "赵辅导老师",
        phone_number: "13800002010",
        campus_id: @campus_a.id,
        care_group_id: @group_a1.id
      },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :created
    assignment_id = json_body.dig("tutor_assignment", "id")

    old_token = login_as_phone("13800002010")
    get "/api/v1/tutor/organization", headers: auth_headers(old_token)
    assert_response :ok

    # Update phone number to new phone
    patch "/api/v1/manager/tutor_assignments/#{assignment_id}",
      params: { phone_number: "13800002011" },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "13800002011", json_body.dig("tutor_assignment", "phone_number")

    # Old phone immediately loses tutor access
    get "/api/v1/tutor/organization", headers: auth_headers(old_token)
    assert_response :forbidden

    # New phone automatically gains tutor role on login
    new_token = login_as_phone("13800002011")
    get "/api/v1/tutor/organization", headers: auth_headers(new_token)
    assert_response :ok
    assert_equal @campus_a.id, json_body["campuses"].first["id"]
  end

  test "tutor organization includes lead_tutor_user care groups even when tutor assignment care_group_id is nil" do
    assignment = Organization::TutorWhitelistManager.create!(
      campus: @campus_a,
      tutor_name: "主教林老师",
      phone_number: "13800002088",
      care_group: nil
    )
    @group_a2.update!(lead_tutor_user: assignment.user)

    tutor_token = login_as_phone("13800002088")
    get "/api/v1/tutor/organization", headers: auth_headers(tutor_token)
    assert_response :ok
    assert_equal @group_a2.id, json_body["primary_care_group_id"]
    assert_equal [ @group_a2.id ], json_body["assigned_care_group_ids"]

    groups = json_body["campuses"].first["care_groups"]
    lead_group = groups.find { |g| g["id"] == @group_a2.id }
    other_group = groups.find { |g| g["id"] == @group_a1.id }
    assert_equal true, lead_group["is_primary"]
    assert_equal false, other_group["is_primary"]
  end

  test "manager tutor_assignments index preloads user_roles without N+1 queries" do
    4.times do |idx|
      Organization::TutorWhitelistManager.create!(
        campus: @campus_a,
        tutor_name: "白名单老师#{idx}",
        phone_number: "1380000210#{idx}",
        care_group: @group_a1
      )
    end

    user_roles_queries = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql].to_s
      next if payload[:name] == "SCHEMA"

      user_roles_queries << sql if sql.include?('"user_roles"')
    end

    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      get "/api/v1/manager/tutor_assignments", headers: auth_headers(@manager_token)
    end

    assert_response :ok
    assert_equal 4, json_body.fetch("tutor_assignments").size
    # 1 eager load for authenticated manager's session + 1 eager load for all 4 listed tutors (no N+1)
    assert_operator user_roles_queries.size, :<=, 2,
      "Expected preloaded user_roles without N+1, got #{user_roles_queries.size}: #{user_roles_queries.inspect}"
  end

  test "non-manager roles cannot list, create, or modify tutor whitelist" do
    existing = Organization::TutorWhitelistManager.create!(
      campus: @campus_a,
      tutor_name: "林老师",
      phone_number: "13800002005",
      care_group: @group_a1
    )
    tutor_token = login_as_phone("13800002005")

    parent_user = User.create!(phone_number: "13800002007", display_name: "乐乐妈妈")
    parent_user.user_roles.create!(role: User::PARENT, active: true)
    parent_token = login_as_phone("13800002007")

    guest_token = login_as_phone("13900002006")

    [ tutor_token, parent_token, guest_token ].each do |token|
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

      patch "/api/v1/manager/tutor_assignments/#{existing.id}",
        params: { active: false },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden
    end
  end
end
