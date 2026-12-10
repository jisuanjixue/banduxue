require "test_helper"

class GuestPhoneAuthAndLimitedAiDiagnosisTest < ActionDispatch::IntegrationTest
  VALID_PNG = WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES

  test "guest referral landing locks first valid parent attribution, enforces strict cross-device 2-run AI diagnosis quota, and streams leads to manager" do
    fixture = setup_referral_fixture
    ref_code = "rp#{fixture[:mom].id}s#{fixture[:stu_lele].id}"
    other_ref_code = "rp#{fixture[:other_mom].id}s#{fixture[:stu_duoduo].id}"

    # 1) Unauthenticated visitor hitting public guest landing with referral code sees privacy-safe endorsement banner
    get "/api/v1/guest/landing", params: { ref: ref_code }
    assert_response :ok
    assert_equal false, json_body["authenticated"]
    assert_equal 2, json_body["quota_limit"]
    assert_equal 2, json_body["remaining_quota"]
    assert_equal "同班家长推荐 · 乐乐妈妈邀您体验", json_body.dig("referrer", "endorsement_label")
    assert_equal "乐乐", json_body.dig("referrer", "student_nickname")
    assert_equal ref_code, json_body.dig("referrer", "referral_code")
    # Public/guest banner MUST NOT leak internal DB IDs, legal name, or full school class
    assert_nil json_body.dig("referrer", "parent_user_id")
    assert_nil json_body.dig("referrer", "student_id")
    assert_nil json_body.dig("referrer", "campus_id")
    assert_nil json_body.dig("referrer", "student_full_name")
    assert_nil json_body.dig("referrer", "school_class_name")

    # 2) Unauthenticated visitor cannot upload diagnosis photo before phone authorization
    post "/api/v1/guest/diagnoses",
      params: { file: uploaded_png("guest_math_1.png") }
    assert_response :unauthorized

    # 3) Prospective parent authorizes phone via WeChat login with referral code -> enters guest role & creates real-time lead
    post "/api/v1/auth/wechat_phone_login",
      params: {
        login_code: "wx_guest_device_1",
        phone_code: "mock_phone:13911112222",
        referral_code: ref_code
      },
      as: :json
    assert_response :ok
    assert_equal "guest", json_body.dig("user", "active_role")
    assert_equal [], json_body.dig("workspace_navigation", "tabs")
    device1_token = json_body["token"]
    assert device1_token.present?

    # Authenticated guest landing shows locked first referrer & 2/2 remaining quota
    get "/api/v1/guest/landing", headers: auth_headers(device1_token)
    assert_response :ok
    assert_equal true, json_body["authenticated"]
    assert_equal 2, json_body["remaining_quota"]
    assert_equal 0, json_body["used_count"]
    assert_equal false, json_body["quota_exhausted"]
    assert_equal ref_code, json_body.dig("referrer", "referral_code")
    assert_equal "同班家长推荐 · 乐乐妈妈邀您体验", json_body.dig("referrer", "endorsement_label")

    # 4) First free AI diagnosis succeeds, stores private photo, returns weak points/cause/guidance, remaining 1/2
    AiGateway.adapter.calls.clear
    post "/api/v1/guest/diagnoses",
      params: {
        file: uploaded_png("guest_math_1.png"),
        child_grade: 3
      },
      headers: auth_headers(device1_token)
    assert_response :created
    diag1 = json_body["diagnosis"]
    assert_equal "succeeded", diag1["status"]
    assert_equal "数学", diag1["subject"]
    assert_equal 3, diag1["child_grade"]
    assert diag1["weak_knowledge_points"].any?
    assert diag1["mistake_summary"].present?
    assert diag1["cause_analysis"].present?
    assert diag1["home_guidance"].present?
    assert_equal false, diag1.dig("source_photo", "storage_public")
    assert diag1.dig("source_photo", "signed_url").present?
    assert_equal 1, json_body.dig("lead", "diagnosis_used_count")
    assert_equal 1, json_body.dig("lead", "remaining_quota")
    assert_equal false, json_body.dig("lead", "quota_exhausted")
    assert_equal 1, AiGateway.adapter.calls.size

    # Guest can download their own private diagnosis photo via signed URL
    get diag1.dig("source_photo", "signed_url")
    assert_response :ok
    assert_equal VALID_PNG, response.body.b

    # 5) Cross-device re-login with the SAME phone number & a DIFFERENT referral code:
    #    - First valid referrer MUST stay locked to Mom (Lele), NOT overwritten by Other Mom
    #    - Free diagnosis quota MUST NOT reset (still 1/2 remaining)
    post "/api/v1/auth/wechat_phone_login",
      params: {
        login_code: "wx_guest_device_2",
        phone_code: "mock_phone:13911112222",
        referral_code: other_ref_code
      },
      as: :json
    assert_response :ok
    device2_token = json_body["token"]

    get "/api/v1/guest/landing",
      params: { ref: other_ref_code },
      headers: auth_headers(device2_token)
    assert_response :ok
    assert_equal 1, json_body["used_count"]
    assert_equal 1, json_body["remaining_quota"]
    assert_equal ref_code, json_body.dig("referrer", "referral_code")
    assert_equal "乐乐", json_body.dig("referrer", "student_nickname")

    # Guest index & own show endpoints return 200 OK
    get "/api/v1/guest/diagnoses", headers: auth_headers(device2_token)
    assert_response :ok
    assert_equal 1, json_body["diagnoses"].size

    get "/api/v1/guest/diagnoses/#{diag1['id']}", headers: auth_headers(device2_token)
    assert_response :ok
    assert_equal diag1["id"], json_body.dig("diagnosis", "id")

    # 6) Second free AI diagnosis succeeds -> remaining 0/2
    post "/api/v1/guest/diagnoses",
      params: {
        file: uploaded_png("guest_chinese_2.png"),
        child_grade: 4
      },
      headers: auth_headers(device2_token)
    assert_response :created
    diag2 = json_body["diagnosis"]
    assert_equal "succeeded", diag2["status"]
    assert_equal "语文", diag2["subject"]
    assert_equal 2, json_body.dig("lead", "diagnosis_used_count")
    assert_equal 0, json_body.dig("lead", "remaining_quota")
    assert_equal true, json_body.dig("lead", "quota_exhausted")
    assert_equal 2, AiGateway.adapter.calls.size

    # 7) Third diagnosis attempt is STRICTLY blocked with ZERO new AiGateway calls and guides to TrialPass
    post "/api/v1/guest/diagnoses",
      params: {
        file: uploaded_png("guest_math_3.png"),
        child_grade: 4
      },
      headers: auth_headers(device2_token)
    assert_response :unprocessable_entity
    assert_equal "guest_diagnosis_quota_exhausted", json_body["code"]
    assert_equal true, json_body.dig("details", "show_trial_pass_guide")
    assert_equal 0, json_body.dig("details", "remaining_quota")
    assert_equal 2, AiGateway.adapter.calls.size

    # 8) Manager sees real-time prospective lead with full phone, diagnosis summary, and locked referrer parent
    get "/api/v1/manager/guest_leads", headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    assert_equal 1, json_body.dig("summary", "total_leads_count")
    assert_equal 1, json_body.dig("summary", "diagnosed_leads_count")
    assert_equal 1, json_body.dig("summary", "referred_leads_count")
    assert_equal 1, json_body.dig("summary", "quota_exhausted_count")

    lead_row = json_body["guest_leads"].first
    assert_equal "13911112222", lead_row["phone_number"]
    assert_equal 2, lead_row["diagnosis_used_count"]
    assert_equal 4, lead_row["latest_grade"]
    assert_equal "语文", lead_row["latest_subject"]
    assert lead_row["latest_weak_points_summary"].present?
    assert lead_row["last_diagnosed_at"].present?
    assert_equal "老家长推荐", lead_row["referral_source_label"]
    assert_equal "乐乐妈妈", lead_row.dig("referrer", "parent_name")
    assert_equal "乐乐妈妈", lead_row.dig("referrer", "display_label")
    assert_equal "乐乐", lead_row.dig("referrer", "student_nickname")
    assert_equal 2, lead_row["recent_diagnoses"].size

    # Manager filters: referral_type=referred and diagnosed_only=true
    get "/api/v1/manager/guest_leads",
      params: { referral_type: "referred", diagnosed_only: "true" },
      headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    assert_equal 1, json_body["guest_leads"].size
    assert_equal "13911112222", json_body.dig("guest_leads", 0, "phone_number")
  end

  test "enforces content moderation, AI timeout quota refund, organic direct visits, and strict role/privacy isolation" do
    fixture = setup_referral_fixture

    # 1) Organic direct guest (no referral code, invalid spoofed ref ignored safely)
    post "/api/v1/auth/wechat_phone_login",
      params: {
        login_code: "wx_organic_1",
        phone_code: "mock_phone:13933334444",
        referral_code: "rp999999s888888"
      },
      as: :json
    assert_response :ok
    organic_token = json_body["token"]

    # 2) Unsafe uploaded image is rejected by WeChat moderation without consuming quota or calling AI
    AiGateway.adapter.calls.clear
    post "/api/v1/guest/diagnoses",
      params: { file: uploaded_png("unsafe_adult_upload.png") },
      headers: auth_headers(organic_token)
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]
    assert_equal 0, AiGateway.adapter.calls.size

    # 3) AI 15s timeout marks diagnosis failed and refunds quota so transient AI failure doesn't burn free trial
    AiGateway.adapter.simulate_timeout!(:analyze_study_images)
    post "/api/v1/guest/diagnoses",
      params: { file: uploaded_png("guest_math_retry.png"), child_grade: 2 },
      headers: auth_headers(organic_token)
    assert_response :created
    assert_equal "failed", json_body.dig("diagnosis", "status")
    assert_equal "ai_timeout", json_body.dig("diagnosis", "error_code")
    assert_equal 0, json_body.dig("lead", "diagnosis_used_count")
    assert_equal 2, json_body.dig("lead", "remaining_quota")

    # 4) Malformed/empty AI JSON preserves user-friendly InvalidResponseError message & refunds quota
    AiGateway.adapter.reset_simulations!
    AiGateway.adapter.stub_response(:analyze_study_images, { mistake_summary: "", cause_analysis: "" })
    post "/api/v1/guest/diagnoses",
      params: { file: uploaded_png("guest_blurry.png"), child_grade: 2 },
      headers: auth_headers(organic_token)
    assert_response :created
    assert_equal "failed", json_body.dig("diagnosis", "status")
    assert_equal "ai_error", json_body.dig("diagnosis", "error_code")
    assert_includes json_body.dig("diagnosis", "error_message"), "未能识别出清晰的错题薄弱点"
    assert_equal 0, json_body.dig("lead", "diagnosis_used_count")

    # 5) Unsafe AI text output is blocked by ContentModerationGuard and does NOT refund quota (anti-abuse)
    AiGateway.adapter.reset_simulations!
    post "/api/v1/guest/diagnoses",
      params: { file: uploaded_png("risky_text_output.png"), child_grade: 2 },
      headers: auth_headers(organic_token)
    assert_response :created
    assert_equal "failed", json_body.dig("diagnosis", "status")
    assert_equal "content_safety", json_body.dig("diagnosis", "error_code")
    assert_nil json_body.dig("diagnosis", "mistake_summary")
    assert_equal 1, json_body.dig("lead", "diagnosis_used_count")

    # 6) Valid diagnosis succeeds -> uses 2nd quota slot; media privacy blocks other guests/tutors/parents
    post "/api/v1/guest/diagnoses",
      params: { file: uploaded_png("guest_clean.png"), child_grade: 2 },
      headers: auth_headers(organic_token)
    assert_response :created
    diag_id = json_body.dig("diagnosis", "id")
    media_asset_id = json_body.dig("diagnosis", "source_photo", "media_asset_id")
    assert_equal "succeeded", json_body.dig("diagnosis", "status")
    assert_equal 2, json_body.dig("lead", "diagnosis_used_count")

    # Non-guest roles (e.g., Tutor / Parent) are forbidden from /api/v1/guest/diagnoses
    get "/api/v1/guest/diagnoses", headers: auth_headers(fixture[:tutor_token])
    assert_response :forbidden

    # Scene param & explicit referrer_parent_id+referrer_student_id resolve validly; archived student ignored
    get "/api/v1/guest/landing", params: { scene: "rp#{fixture[:mom].id}s#{fixture[:stu_lele].id}" }
    assert_response :ok
    assert_equal "同班家长推荐 · 乐乐妈妈邀您体验", json_body.dig("referrer", "endorsement_label")

    get "/api/v1/guest/landing", params: { referrer_parent_id: fixture[:mom].id, referrer_student_id: fixture[:stu_lele].id }
    assert_response :ok
    assert_equal "乐乐", json_body.dig("referrer", "student_nickname")

    fixture[:stu_duoduo].update!(lifecycle_status: Student::ARCHIVED, archived_at: Time.current)
    get "/api/v1/guest/landing", params: { ref: "rp#{fixture[:other_mom].id}s#{fixture[:stu_duoduo].id}" }
    assert_response :ok
    assert_nil json_body["referrer"]

    # Guest can sign own diagnosis photo, Manager can sign it, Tutor & another Guest CANNOT
    get "/api/v1/media_assets/#{media_asset_id}/signed_url", headers: auth_headers(organic_token)
    assert_response :ok

    get "/api/v1/media_assets/#{media_asset_id}/signed_url", headers: auth_headers(fixture[:manager_token])
    assert_response :ok

    get "/api/v1/media_assets/#{media_asset_id}/signed_url", headers: auth_headers(fixture[:tutor_token])
    assert_response :forbidden

    other_guest_token = login_as_phone("13955556666")
    get "/api/v1/media_assets/#{media_asset_id}/signed_url", headers: auth_headers(other_guest_token)
    assert_response :forbidden

    get "/api/v1/guest/diagnoses/#{diag_id}", headers: auth_headers(other_guest_token)
    assert_response :not_found

    # 6) Role isolation: Tutor, Parent, and Guest are strictly forbidden from Manager leads feed
    get "/api/v1/manager/guest_leads", headers: auth_headers(fixture[:tutor_token])
    assert_response :forbidden

    get "/api/v1/manager/guest_leads", headers: auth_headers(fixture[:mom_token])
    assert_response :forbidden

    get "/api/v1/manager/guest_leads", headers: auth_headers(organic_token)
    assert_response :forbidden

    # Manager filters by referral_type=organic and sees organic guest with "自然到访"
    get "/api/v1/manager/guest_leads",
      params: { referral_type: "organic" },
      headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    organic_lead = json_body["guest_leads"].find { |l| l["phone_number"] == "13933334444" }
    assert organic_lead.present?
    assert_equal "自然到访", organic_lead["referral_source_label"]
    assert_nil organic_lead["referrer"]
  end

  private

  def uploaded_png(filename)
    Rack::Test::UploadedFile.new(
      StringIO.new(VALID_PNG),
      "image/png",
      true,
      original_filename: filename
    )
  end

  def setup_referral_fixture
    campus = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800008800")
    school_class = campus.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    care_group = campus.care_groups.create!(name: "三年级晚托组", grade_band_description: "3-4年级")

    manager = User.create!(phone_number: "13800009610", display_name: "王店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus, tutor_name: "李老师", phone_number: "13800009611", care_group: care_group
    )

    stu_lele = Student.create!(
      campus: campus, school_class: school_class, care_group: care_group,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 30.days
    )
    stu_duoduo = Student.create!(
      campus: campus, school_class: school_class, care_group: care_group,
      full_name: "林朵朵", nickname: "朵朵", grade: 3, care_expires_on: Date.current + 30.days
    )

    mom = User.create!(phone_number: "13800009621", display_name: "乐乐妈妈", wechat_openid: "openid_mom_9621")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_lele, user: mom, relation_label: "妈妈", is_primary: true)

    other_mom = User.create!(phone_number: "13800009622", display_name: "朵朵妈妈", wechat_openid: "openid_mom_9622")
    other_mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_duoduo, user: other_mom, relation_label: "妈妈", is_primary: true)

    {
      campus: campus,
      stu_lele: stu_lele,
      stu_duoduo: stu_duoduo,
      mom: mom,
      other_mom: other_mom,
      manager_token: login_as_phone("13800009610"),
      tutor_token: login_as_phone("13800009611"),
      mom_token: login_as_phone("13800009621")
    }
  end
end
