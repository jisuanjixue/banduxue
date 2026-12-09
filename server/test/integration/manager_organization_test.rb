require "test_helper"

class ManagerOrganizationTest < ActionDispatch::IntegrationTest
  setup do
    @manager = User.create!(phone_number: "13800001000", display_name: "王店长")
    @manager.user_roles.create!(role: User::MANAGER, active: true)
    @manager_token = login_as_phone("13800001000")

    @tutor = User.create!(phone_number: "13800001002", display_name: "李老师")
    @tutor.user_roles.create!(role: User::TUTOR, active: true)
    @tutor_token = login_as_phone("13800001002")

    @parent = User.create!(phone_number: "13800001003", display_name: "乐乐妈妈")
    @parent.user_roles.create!(role: User::PARENT, active: true)
    @parent_token = login_as_phone("13800001003")

    @guest_token = login_as_phone("13900001004")
  end

  test "manager creates, lists, and edits multiple campuses" do
    post "/api/v1/manager/campuses",
      params: {
        name: "实验小学南门总校",
        address: "文教路 88 号二楼",
        contact_phone: "13800001000",
        status: "open"
      },
      headers: auth_headers(@manager_token),
      as: :json

    assert_response :created
    campus_id = json_body.dig("campus", "id")
    assert_equal "实验小学南门总校", json_body.dig("campus", "name")
    assert_equal "open", json_body.dig("campus", "status")

    # Create second branch campus for multi-campus coexistence
    post "/api/v1/manager/campuses",
      params: {
        name: "实验小学东门分校",
        address: "学府街 12 号",
        contact_phone: "13800001009",
        status: "open"
      },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :created

    # Edit first campus
    patch "/api/v1/manager/campuses/#{campus_id}",
      params: { address: "文教路 90 号三楼", status: "closed" },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "文教路 90 号三楼", json_body.dig("campus", "address")
    assert_equal "closed", json_body.dig("campus", "status")

    # List returns both campuses
    get "/api/v1/manager/campuses", headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal 2, json_body["campuses"].size
  end

  test "manager creates and edits school classes with duplicate prevention and grade bounds" do
    campus = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800001000")

    post "/api/v1/manager/campuses/#{campus.id}/school_classes",
      params: { school_name: "实验小学", grade: 3, class_number: 2 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :created
    class_id = json_body.dig("school_class", "id")
    assert_equal "实验小学3年级2班", json_body.dig("school_class", "full_name")

    # Duplicate school_name + grade + class_number in same campus is rejected
    post "/api/v1/manager/campuses/#{campus.id}/school_classes",
      params: { school_name: "实验小学", grade: 3, class_number: 2 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "validation_failed", json_body["code"]

    # Out-of-range grade (grade 7) is rejected
    post "/api/v1/manager/campuses/#{campus.id}/school_classes",
      params: { school_name: "实验小学", grade: 7, class_number: 1 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity

    # Edit school class
    patch "/api/v1/manager/school_classes/#{class_id}",
      params: { class_number: 4 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "实验小学3年级4班", json_body.dig("school_class", "full_name")

    # List school classes for campus
    get "/api/v1/manager/campuses/#{campus.id}/school_classes", headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal 1, json_body["school_classes"].size
    assert_equal "实验小学3年级4班", json_body["school_classes"].first["full_name"]
  end

  test "manager creates and edits care groups with lead tutor assignment" do
    campus = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800001000")
    Organization::TutorWhitelistManager.create!(
      campus: campus,
      tutor_name: "李老师",
      phone_number: @tutor.phone_number
    )

    post "/api/v1/manager/campuses/#{campus.id}/care_groups",
      params: {
        name: "三四年级晚托一组",
        grade_band_description: "3-4年级（专注作业效率与错题订正）",
        lead_tutor_user_id: @tutor.id
      },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :created
    group_id = json_body.dig("care_group", "id")
    assert_equal "三四年级晚托一组", json_body.dig("care_group", "name")
    assert_equal @tutor.id, json_body.dig("care_group", "lead_tutor_user_id")
    assert_equal "李老师", json_body.dig("care_group", "lead_tutor_name")

    # Non-whitelisted parent or nonexistent user ID cannot be assigned as lead tutor (422, never 500)
    post "/api/v1/manager/campuses/#{campus.id}/care_groups",
      params: { name: "无效主教组", lead_tutor_user_id: @parent.id },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity

    post "/api/v1/manager/campuses/#{campus.id}/care_groups",
      params: { name: "不存在主教组", lead_tutor_user_id: 999999 },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity

    patch "/api/v1/manager/care_groups/#{group_id}",
      params: { name: "中高年级晚托一组", grade_band_description: "3-6年级专项整理" },
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :ok
    assert_equal "中高年级晚托一组", json_body.dig("care_group", "name")

    get "/api/v1/manager/campuses/#{campus.id}/care_groups", headers: auth_headers(@manager_token)
    assert_response :ok
    assert_equal 1, json_body["care_groups"].size
  end

  test "non-manager roles cannot create or modify campuses, school classes, or care groups" do
    campus = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800001000")
    school_class = campus.school_classes.create!(school_name: "实验小学", grade: 1, class_number: 1)
    care_group = campus.care_groups.create!(name: "低年级一组", grade_band_description: "1-2年级")

    [ @tutor_token, @parent_token, @guest_token ].each do |token|
      post "/api/v1/manager/campuses",
        params: { name: "非法校区" },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden

      patch "/api/v1/manager/campuses/#{campus.id}",
        params: { name: "篡改校区" },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden

      post "/api/v1/manager/campuses/#{campus.id}/school_classes",
        params: { school_name: "实验小学", grade: 2, class_number: 1 },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden

      patch "/api/v1/manager/school_classes/#{school_class.id}",
        params: { class_number: 9 },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden

      post "/api/v1/manager/campuses/#{campus.id}/care_groups",
        params: { name: "非法小组" },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden

      patch "/api/v1/manager/care_groups/#{care_group.id}",
        params: { name: "篡改小组" },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden
    end
  end

  test "campus and class text inputs are moderated by WechatGateway before saving" do
    assert_no_difference "Campus.count" do
      post "/api/v1/manager/campuses",
        params: { name: "违规代写保过中心", address: "测试地址" },
        headers: auth_headers(@manager_token),
        as: :json
    end
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]
  end
end
