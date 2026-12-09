require "test_helper"

class ContentSafetyAndPrivateMediaTest < ActionDispatch::IntegrationTest
  VALID_PNG = WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES

  test "text content safety guard accepts safe profile updates and rejects risky text without persisting" do
    tutor = User.create!(phone_number: "13800004444", display_name: "张老师")
    tutor.user_roles.create!(role: "tutor", active: true)
    token = login_as_phone("13800004444")

    # Safe text persists
    patch "/api/v1/session/profile",
      params: { display_name: "张敏辅导老师" },
      headers: auth_headers(token),
      as: :json
    assert_response :ok
    assert_equal "张敏辅导老师", json_body.dig("user", "display_name")

    # Risky text is rejected by WechatGateway and must NOT be persisted
    patch "/api/v1/session/profile",
      params: { display_name: "代写保过广告账号" },
      headers: auth_headers(token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    get "/api/v1/session", headers: auth_headers(token)
    assert_response :ok
    assert_equal "张敏辅导老师", json_body.dig("user", "display_name")
  end

  test "image content safety guard blocks risky uploads before saving MediaAsset or ActiveStorage::Blob" do
    tutor = User.create!(phone_number: "13800005555", display_name: "林老师")
    tutor.user_roles.create!(role: "tutor", active: true)
    token = login_as_phone("13800005555")

    unsafe_file = Rack::Test::UploadedFile.new(
      StringIO.new("UNSAFE_IMAGE_PAYLOAD"),
      "image/png",
      true,
      original_filename: "unsafe_homework.png"
    )

    assert_no_difference [ "MediaAsset.count", "ActiveStorage::Blob.count" ] do
      post "/api/v1/media_assets",
        params: { file: unsafe_file, category: "homework" },
        headers: auth_headers(token)
    end

    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]
  end

  test "private media enforces campus isolation, co-parent sharing, upload authorization, and fail-closed defaults" do
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800006000")
    campus_b = Campus.create!(name: "东门分校", address: "东门街 18 号", contact_phone: "13800006009")
    school_class_a = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 1)
    group_a = campus_a.care_groups.create!(name: "中高年级组", grade_band_description: "3-6年级")
    group_b = campus_b.care_groups.create!(name: "分校组", grade_band_description: "1-6年级")

    student_a = Student.create!(
      campus: campus_a,
      school_class: school_class_a,
      care_group: group_a,
      full_name: "陈乐乐",
      nickname: "乐乐",
      grade: 3,
      care_expires_on: Date.current + 30.days
    )

    manager = User.create!(phone_number: "13800006660", display_name: "王店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    parent_a = User.create!(phone_number: "13800006661", display_name: "乐乐妈妈")
    parent_a.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: student_a, user: parent_a, relation_label: "妈妈", is_primary: true)

    co_parent_a = User.create!(phone_number: "13800006665", display_name: "乐乐爸爸")
    co_parent_a.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: student_a, user: co_parent_a, relation_label: "爸爸", is_primary: false)

    parent_b = User.create!(phone_number: "13800006662", display_name: "无关家长")
    parent_b.user_roles.create!(role: User::PARENT, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus_a,
      tutor_name: "李老师",
      phone_number: "13800006663",
      care_group: group_a
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b,
      tutor_name: "陈分校老师",
      phone_number: "13800006666",
      care_group: group_b
    )

    manager_token = login_as_phone("13800006660")
    parent_a_token = login_as_phone("13800006661")
    co_parent_a_token = login_as_phone("13800006665")
    parent_b_token = login_as_phone("13800006662")
    tutor_a_token = login_as_phone("13800006663")
    tutor_b_token = login_as_phone("13800006666")
    guest_token = login_as_phone("13900006664")

    # Guest cannot upload internal media assets
    post "/api/v1/media_assets",
      params: { file: build_safe_png, category: "handwriting_sample" },
      headers: auth_headers(guest_token)
    assert_response :forbidden

    # Cross-campus Tutor and unrelated Parent cannot upload media attached to student_a
    post "/api/v1/media_assets",
      params: { file: build_safe_png, category: "homework", student_id: student_a.id },
      headers: auth_headers(tutor_b_token)
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    post "/api/v1/media_assets",
      params: { file: build_safe_png, category: "homework", student_id: student_a.id },
      headers: auth_headers(parent_b_token)
    assert_response :forbidden
    assert_equal "student_access_denied", json_body["code"]

    # Bound Parent A uploads a student-scoped image -> campus_id auto-derived from student_a
    post "/api/v1/media_assets",
      params: { file: build_safe_png, category: "handwriting_sample", student_id: student_a.id },
      headers: auth_headers(parent_a_token)
    assert_response :created

    asset_id = json_body.dig("media_asset", "id")
    assert asset_id.present?
    assert_equal student_a.id, json_body.dig("media_asset", "student_id")
    assert_equal campus_a.id, json_body.dig("media_asset", "campus_id")
    assert_equal false, json_body.dig("media_asset", "storage_public")

    # Primary Parent A receives a 15-minute short-lived signed URL
    get "/api/v1/media_assets/#{asset_id}/signed_url", headers: auth_headers(parent_a_token)
    assert_response :ok
    assert_equal 900, json_body["expires_in_seconds"]
    signed_url = json_body["signed_url"]
    assert_includes signed_url, "/rails/active_storage/disk/"

    # Signed URL serves the exact uploaded image bytes
    get signed_url
    assert_response :ok
    assert_equal VALID_PNG, response.body.b

    # Bound Co-Parent A (Dad), Same-Campus Tutor A, and Manager are all authorized
    [ co_parent_a_token, tutor_a_token, manager_token ].each do |authorized_token|
      get "/api/v1/media_assets/#{asset_id}/signed_url", headers: auth_headers(authorized_token)
      assert_response :ok
      assert json_body["signed_url"].present?
    end

    # Cross-campus Tutor B, unrelated Parent B, and Guest are strictly rejected (403)
    [ tutor_b_token, parent_b_token, guest_token ].each do |denied_token|
      get "/api/v1/media_assets/#{asset_id}/signed_url", headers: auth_headers(denied_token)
      assert_response :forbidden
    end

    # Unscoped media (no student_id or campus_id) fails closed for unrelated Tutor
    post "/api/v1/media_assets",
      params: { file: build_safe_png, category: "general" },
      headers: auth_headers(parent_a_token)
    assert_response :created
    unscoped_asset_id = json_body.dig("media_asset", "id")

    get "/api/v1/media_assets/#{unscoped_asset_id}/signed_url", headers: auth_headers(parent_a_token)
    assert_response :ok

    get "/api/v1/media_assets/#{unscoped_asset_id}/signed_url", headers: auth_headers(manager_token)
    assert_response :ok

    get "/api/v1/media_assets/#{unscoped_asset_id}/signed_url", headers: auth_headers(tutor_a_token)
    assert_response :forbidden
    assert_equal "media_access_denied", json_body["code"]

    # Unauthenticated request is rejected
    get "/api/v1/media_assets/#{asset_id}/signed_url"
    assert_response :unauthorized

    # Guest requesting a nonexistent ID still receives 403 (no 404 enumeration leak)
    get "/api/v1/media_assets/999999/signed_url", headers: auth_headers(guest_token)
    assert_response :forbidden
    assert_equal "guest_access_denied", json_body["code"]
  end

  private

  def build_safe_png
    Rack::Test::UploadedFile.new(
      StringIO.new(VALID_PNG),
      "image/png",
      true,
      original_filename: "handwriting_sample.png"
    )
  end
end
