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

  test "private media upload issues short-lived signed URLs exclusively to authorized roles" do
    parent_a = User.create!(phone_number: "13800006661", display_name: "乐乐妈妈")
    parent_a.user_roles.create!(role: "parent", active: true)

    parent_b = User.create!(phone_number: "13800006662", display_name: "浩宇爸爸")
    parent_b.user_roles.create!(role: "parent", active: true)

    tutor = User.create!(phone_number: "13800006663", display_name: "李老师")
    tutor.user_roles.create!(role: "tutor", active: true)

    parent_a_token = login_as_phone("13800006661")
    parent_b_token = login_as_phone("13800006662")
    tutor_token = login_as_phone("13800006663")
    guest_token = login_as_phone("13900006664")

    safe_file = Rack::Test::UploadedFile.new(
      StringIO.new(VALID_PNG),
      "image/png",
      true,
      original_filename: "handwriting_sample.png"
    )

    # Guest cannot upload internal media assets
    post "/api/v1/media_assets",
      params: { file: safe_file, category: "handwriting_sample" },
      headers: auth_headers(guest_token)
    assert_response :forbidden

    # Parent A uploads a safe image into private storage
    safe_file_2 = Rack::Test::UploadedFile.new(
      StringIO.new(VALID_PNG),
      "image/png",
      true,
      original_filename: "handwriting_sample.png"
    )
    post "/api/v1/media_assets",
      params: { file: safe_file_2, category: "handwriting_sample" },
      headers: auth_headers(parent_a_token)
    assert_response :created

    asset_id = json_body.dig("media_asset", "id")
    assert asset_id.present?
    assert_equal false, json_body.dig("media_asset", "storage_public")

    # Owner parent A receives a 15-minute short-lived signed URL
    get "/api/v1/media_assets/#{asset_id}/signed_url", headers: auth_headers(parent_a_token)
    assert_response :ok
    assert_equal 900, json_body["expires_in_seconds"]
    signed_url = json_body["signed_url"]
    assert signed_url.present?
    assert_includes signed_url, "/rails/active_storage/disk/"

    # Signed URL serves the exact uploaded image bytes
    get signed_url
    assert_response :ok
    assert_equal VALID_PNG, response.body.b

    # Tutor is authorized to request a signed URL for campus review
    get "/api/v1/media_assets/#{asset_id}/signed_url", headers: auth_headers(tutor_token)
    assert_response :ok
    assert json_body["signed_url"].present?

    # Unrelated Parent B and Guest are strictly rejected
    get "/api/v1/media_assets/#{asset_id}/signed_url", headers: auth_headers(parent_b_token)
    assert_response :forbidden

    get "/api/v1/media_assets/#{asset_id}/signed_url", headers: auth_headers(guest_token)
    assert_response :forbidden

    # Unauthenticated request is rejected
    get "/api/v1/media_assets/#{asset_id}/signed_url"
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
