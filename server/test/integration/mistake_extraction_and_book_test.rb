require "test_helper"

class MistakeExtractionAndBookTest < ActionDispatch::IntegrationTest
  VALID_PNG = WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES

  test "marking a daily report photo or uploading a mistake photo extracts multiple MistakeRecords asynchronously with private signed URLs" do
    fixture = setup_mistake_fixture
    today = Date.current.iso8601

    # 1) DailyReport photo with contains_mistake: true triggers async AI multi-mistake extraction
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos",
      params: {
        report_date: today,
        file: build_png("daily_mistakes_1.png"),
        contains_mistake: true
      },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    first_photo = json_body.dig("daily_report", "photos", 0)
    assert_equal true, first_photo["contains_mistake"]
    assert_equal "succeeded", first_photo.dig("mistake_extraction", "status")
    assert_equal 3, first_photo.dig("mistake_extraction", "extracted_count")

    # 2) Staff Mistake Book lists all 3 extracted records with subject, summary, tags, cause, and signed photo URL
    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal 3, json_body.dig("summary", "total_count")
    assert_equal 3, json_body.dig("summary", "pending_count")
    assert_equal 3, json_body["mistakes"].size

    first_mistake = json_body["mistakes"].first
    assert_includes MistakeRecord::SUBJECTS, first_mistake["subject"]
    assert first_mistake["question_summary"].present?
    assert first_mistake["knowledge_tags"].is_a?(Array) && first_mistake["knowledge_tags"].any?
    assert first_mistake["cause_diagnosis"].present?
    assert_equal "pending_correction", first_mistake["status"]
    assert_equal "待订正", first_mistake["status_label"]
    assert_equal "ai_vision", first_mistake["source"]
    assert_equal false, first_mistake.dig("source_photo", "storage_public")
    assert first_mistake.dig("source_photo", "signed_url").present?

    get first_mistake.dig("source_photo", "signed_url")
    assert_response :ok
    assert_equal VALID_PNG, response.body.b

    # 3) Toggling contains_mistake false -> true on another DailyReport photo extracts once (idempotent on repeat PATCH)
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos",
      params: {
        report_date: today,
        file: build_png("daily_mistakes_2.png"),
        contains_mistake: false
      },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    second_photo_id = json_body.dig("daily_report", "photos", 1, "id")
    assert_nil json_body.dig("daily_report", "photos", 1, "mistake_extraction")

    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos/#{second_photo_id}",
      params: { contains_mistake: true },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "succeeded", json_body.dig("daily_report", "photos", 1, "mistake_extraction", "status")

    # Repeat PATCH with contains_mistake: true does not duplicate extracted mistakes
    assert_no_difference [ "MistakeExtraction.count", "MistakeRecord.count" ] do
      patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos/#{second_photo_id}",
        params: { contains_mistake: true },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
    end
    assert_response :ok
    assert_equal 6, json_body.dig("daily_report", "extracted_mistakes").size

    # Unmarking contains_mistake -> false on an unsent draft photo retracts its AI-extracted mistakes
    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos/#{second_photo_id}",
      params: { contains_mistake: false },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_nil json_body.dig("daily_report", "photos", 1, "mistake_extraction")
    assert_equal 3, json_body.dig("daily_report", "extracted_mistakes").size

    # Removing an unsent draft photo with mistakes removes its extracted records AND destroys the orphaned private MediaAsset
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos",
      params: {
        report_date: today,
        file: build_png("draft_to_delete.png"),
        contains_mistake: true
      },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    doomed_photo = json_body.dig("daily_report", "photos", 2)
    doomed_asset_id = doomed_photo["media_asset_id"]
    assert_equal 6, json_body.dig("daily_report", "extracted_mistakes").size

    delete "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos/#{doomed_photo['id']}",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal 3, json_body.dig("daily_report", "extracted_mistakes").size
    assert_not MediaAsset.exists?(doomed_asset_id)

    # Re-mark second photo contains_mistake: true so total DailyReport mistakes = 6 before confirm_send
    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos/#{second_photo_id}",
      params: { contains_mistake: true },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal 6, json_body.dig("daily_report", "extracted_mistakes").size

    # 4) Unsent DailyReport mistakes remain hidden from parent until human confirm_send
    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 0, json_body["mistakes"].size

    # 5) Standalone mistake photo upload on Mistake Book rejects unsafe images before persisting
    unsafe_photo = Rack::Test::UploadedFile.new(
      StringIO.new("UNSAFE_IMAGE_PAYLOAD"), "image/png", true, original_filename: "unsafe_mistake.png"
    )
    assert_no_difference [ "MediaAsset.count", "MistakeExtraction.count", "MistakeRecord.count" ] do
      post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistake_extractions",
        params: { file: unsafe_photo, recorded_date: today },
        headers: auth_headers(fixture[:tutor_a_token])
    end
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # 6) Safe standalone mistake photo extracts 3 records and is immediately visible to bound parent
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistake_extractions",
      params: { file: build_png("standalone_mistake.png"), recorded_date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    assert_equal "succeeded", json_body.dig("extraction", "status")
    assert_equal 3, json_body.dig("extraction", "extracted_count")
    assert_equal 3, json_body["created_mistakes"].size

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 3, json_body["mistakes"].size
    parent_photo_url = json_body.dig("mistakes", 0, "source_photo", "signed_url")
    assert parent_photo_url.present?

    get parent_photo_url
    assert_response :ok
    assert_equal VALID_PNG, response.body.b

    # 7) After Tutor confirms & sends DailyReport, DailyReport-sourced mistakes also become parent-visible
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/apply_template",
      params: { report_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/confirm_send",
      params: { report_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 9, json_body["mistakes"].size
  end

  test "vision timeout or empty extraction supports one-tap retry and manual MistakeRecord fallback linked to the same photo with content moderation" do
    fixture = setup_mistake_fixture
    today = Date.current.iso8601

    # 1) AI 15s vision timeout -> extraction enters failed state and surfaces in active_extractions
    AiGateway.adapter.simulate_timeout!(:analyze_study_images)
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistake_extractions",
      params: { file: build_png("retry_case.png"), recorded_date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    timeout_ext_id = json_body.dig("extraction", "id")
    assert_equal "failed", json_body.dig("extraction", "status")
    assert_equal "ai_timeout", json_body.dig("extraction", "error_code")
    assert_equal true, json_body.dig("extraction", "can_retry")
    assert_equal [], json_body["created_mistakes"]

    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal 1, json_body["active_extractions"].size
    assert_equal timeout_ext_id, json_body.dig("active_extractions", 0, "id")
    assert json_body.dig("active_extractions", 0, "photo", "signed_url").present?

    # 2) Clear timeout & one-tap retry succeeds and extracts 3 MistakeRecords; repeat retry is rejected
    AiGateway.adapter.reset_simulations!
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistake_extractions/#{timeout_ext_id}/retry",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "succeeded", json_body.dig("extraction", "status")
    assert_equal 3, json_body.dig("extraction", "extracted_count")
    assert_equal 3, json_body["created_mistakes"].size

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistake_extractions/#{timeout_ext_id}/retry",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "extraction_not_retryable", json_body["code"]

    # 3) Blurry / empty photo -> extraction enters empty state and supports manual fallback linked to same photo
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistake_extractions",
      params: { file: build_png("blur_homework.png"), recorded_date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    empty_ext_id = json_body.dig("extraction", "id")
    empty_asset_id = json_body.dig("extraction", "media_asset_id")
    assert_equal "empty", json_body.dig("extraction", "status")
    assert_equal "no_mistakes_detected", json_body.dig("extraction", "error_code")
    assert_equal true, json_body.dig("extraction", "can_retry")

    # Manual fallback enforces WeChat text content moderation
    assert_no_difference "MistakeRecord.count" do
      post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
        params: {
          subject: "英语",
          question_summary: "违规代写保过广告英语填空题",
          knowledge_tags: [ "三年级英语" ],
          cause_diagnosis: "主谓一致未注意",
          mistake_extraction_id: empty_ext_id
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
    end
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # Valid manual fallback links to the original private photo and resolves the empty extraction alert
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
      params: {
        subject: "英语",
        question_summary: "He ___ (go) to school by bike every day. 误填 go（正确 goes）。",
        knowledge_tags: [ "三年级英语", "一般现在时单三" ],
        cause_diagnosis: "主语为第三人称单数 He 时，动词漏加 es",
        mistake_extraction_id: empty_ext_id
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    assert_equal "manual", json_body.dig("mistake", "source")
    assert_equal "英语", json_body.dig("mistake", "subject")
    assert_equal "pending_correction", json_body.dig("mistake", "status")
    assert_equal empty_asset_id, json_body.dig("mistake", "source_media_asset_id")
    assert json_body.dig("mistake", "source_photo", "signed_url").present?

    # Once manually resolved, empty extraction drops out of active_extractions attention banner
    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal [], json_body["active_extractions"]

    # 4) AI output containing unsafe text is blocked by content moderation and leaves 0 persisted mistakes
    assert_no_difference "MistakeRecord.count" do
      post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistake_extractions",
        params: { file: build_png("risky_text_photo.png"), recorded_date: today },
        headers: auth_headers(fixture[:tutor_a_token])
    end
    assert_response :created
    assert_equal "failed", json_body.dig("extraction", "status")
    assert_equal "content_safety", json_body.dig("extraction", "error_code")
  end

  test "tutor can edit mistake fields, drive 3-stage status transitions with audit metadata, and cross-campus or expired writes are blocked" do
    fixture = setup_mistake_fixture
    today = Date.current.iso8601

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistake_extractions",
      params: { file: build_png("edit_flow.png"), recorded_date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    mistakes = json_body["created_mistakes"]
    first_id = mistakes[0]["id"]
    second_id = mistakes[1]["id"]

    # 1) Edit subject, question_summary, knowledge_tags, and cause_diagnosis
    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{first_id}",
      params: {
        subject: "英语",
        question_summary: "Look! She ___ (read) a book. 误填 reads（正确 is reading）。",
        knowledge_tags: [ "三年级英语", "现在进行时", "be动词搭配" ],
        cause_diagnosis: "未注意标志词 Look! 提示动作正在进行"
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "英语", json_body.dig("mistake", "subject")
    assert_equal [ "三年级英语", "现在进行时", "be动词搭配" ], json_body.dig("mistake", "knowledge_tags")
    assert_includes json_body.dig("mistake", "cause_diagnosis"), "Look!"

    # Unsafe text on edit is rejected before saving
    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{first_id}",
      params: { cause_diagnosis: "违规代写保过广告描述" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # 2) Drive 3-stage status flow and verify operator & timestamp audit
    initial_status_at = MistakeRecord.find(first_id).status_updated_at
    travel 2.minutes do
      patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{first_id}/status",
        params: { status: "corrected_on_site" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "corrected_on_site", json_body.dig("mistake", "status")
      assert_equal "当场已订正", json_body.dig("mistake", "status_label")
      assert_equal "mastered", json_body.dig("mistake", "next_status")
      assert_equal "李老师", json_body.dig("mistake", "status_updated_by_name")
      assert_operator Time.iso8601(json_body.dig("mistake", "status_updated_at")), :>, initial_status_at
    end

    travel 5.minutes do
      patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{first_id}/status",
        params: { status: "mastered" },
        headers: auth_headers(fixture[:manager_token]),
        as: :json
      assert_response :ok
      assert_equal "mastered", json_body.dig("mistake", "status")
      assert_equal "巩固已通关", json_body.dig("mistake", "status_label")
      assert_equal "pending_correction", json_body.dig("mistake", "next_status")
      assert_equal "王店长", json_body.dig("mistake", "status_updated_by_name")
    end

    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{second_id}/status",
      params: { status: "corrected_on_site" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    # Invalid status value rejected with 422
    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{second_id}/status",
      params: { status: "invalid_status" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity

    # Summary counts reflect 1 pending, 1 corrected_on_site, 1 mastered
    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal 3, json_body.dig("summary", "total_count")
    assert_equal 1, json_body.dig("summary", "pending_count")
    assert_equal 1, json_body.dig("summary", "corrected_count")
    assert_equal 1, json_body.dig("summary", "mastered_count")

    # 3) Cross-campus Tutor B & Parent are blocked from staff endpoints
    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:tutor_b_token])
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{first_id}/status",
      params: { status: "pending_correction" },
      headers: auth_headers(fixture[:tutor_b_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{first_id}/status",
      params: { status: "pending_correction" },
      headers: auth_headers(fixture[:mom_token]),
      as: :json
    assert_response :forbidden
    assert_equal "forbidden_role", json_body["code"]

    # 4) Expired student blocks new mistake writes while remaining readable to staff
    fixture[:stu_grade3].update!(care_expires_on: Date.current - 1.day)

    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok

    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{first_id}/status",
      params: { status: "pending_correction" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]
  end

  test "parent mistake book supports filtering by subject, mastery status, and knowledge tag for in_care and expired students while strictly isolating other students" do
    fixture = setup_mistake_fixture
    today = Date.current.iso8601

    # Seed standalone mistakes for stu_grade3 (2 math + 1 chinese) and stu_grade1 (1 math + 1 chinese)
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistake_extractions",
      params: { file: build_png("parent_book_g3.png"), recorded_date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    g3_mistakes = json_body["created_mistakes"]
    g3_math_id = g3_mistakes.find { |m| m["subject"] == "数学" }["id"]
    g3_chinese_id = g3_mistakes.find { |m| m["subject"] == "语文" }["id"]
    g3_asset_id = g3_mistakes.first["source_media_asset_id"]

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
      params: {
        subject: "英语",
        question_summary: "There ___ (be) two apples on the desk. 误填 is（正确 are）。",
        knowledge_tags: [ "三年级英语", "There be 句型" ],
        cause_diagnosis: "未注意复数名词 two apples 需搭配 are"
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created

    post "/api/v1/staff/students/#{fixture[:stu_grade1].id}/mistake_extractions",
      params: { file: build_png("parent_book_g1.png"), recorded_date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    g1_mistake_id = json_body["created_mistakes"].first["id"]

    # Advance one math mistake to corrected_on_site and the chinese mistake to mastered
    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{g3_math_id}/status",
      params: { status: "corrected_on_site" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes/#{g3_chinese_id}/status",
      params: { status: "mastered" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    # 1) Unfiltered parent view returns only stu_grade3's 4 mistakes with full summary & available_tags
    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_nil json_body["readonly_expired_notice"]
    assert_equal 4, json_body["mistakes"].size
    assert json_body["mistakes"].all? { |m| m["student_id"] == fixture[:stu_grade3].id }
    assert_equal 4, json_body.dig("summary", "total_count")
    assert_equal 2, json_body.dig("summary", "pending_count")
    assert_equal 1, json_body.dig("summary", "corrected_count")
    assert_equal 1, json_body.dig("summary", "mastered_count")
    assert_includes json_body["available_tags"], "There be 句型"

    # 2) Filter by subject, status, and knowledge_tag (and combined)
    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      params: { subject: "数学" },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 2, json_body["mistakes"].size
    assert json_body["mistakes"].all? { |m| m["subject"] == "数学" }
    assert_equal 4, json_body.dig("summary", "total_count")

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      params: { status: "mastered" },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 1, json_body["mistakes"].size
    assert_equal g3_chinese_id, json_body.dig("mistakes", 0, "id")

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      params: { knowledge_tag: "There be 句型" },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 1, json_body["mistakes"].size
    assert_equal "英语", json_body.dig("mistakes", 0, "subject")

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      params: { subject: "数学", status: "corrected_on_site" },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 1, json_body["mistakes"].size
    assert_equal g3_math_id, json_body.dig("mistakes", 0, "id")

    # 3) Parent detail show returns mistake + signed photo URL
    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes/#{g3_math_id}",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal g3_math_id, json_body.dig("mistake", "id")
    assert json_body.dig("mistake", "source_photo", "signed_url").present?

    # 4) Strict multi-student & cross-family privacy isolation
    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:other_parent_token])
    assert_response :forbidden
    assert_equal "student_access_denied", json_body["code"]

    get "/api/v1/parent/students/#{fixture[:stu_grade1].id}/mistakes",
      headers: auth_headers(fixture[:mom_token])
    assert_response :forbidden
    assert_equal "student_access_denied", json_body["code"]

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes/#{g1_mistake_id}",
      headers: auth_headers(fixture[:mom_token])
    assert_response :not_found

    get "/api/v1/media_assets/#{g3_asset_id}/signed_url",
      headers: auth_headers(fixture[:other_parent_token])
    assert_response :forbidden
    assert_equal "media_access_denied", json_body["code"]

    # 5) Expired student keeps full read-only parent access with warm renewal notice + signed photos
    fixture[:stu_grade3].update!(care_expires_on: Date.current - 3.days)

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/mistakes",
      params: { subject: "数学" },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 2, json_body["mistakes"].size
    assert_equal "温情留存只读模式", json_body.dig("readonly_expired_notice", "title")
    assert_equal "南门总校", json_body.dig("readonly_expired_notice", "campus_name")
    assert_equal "13800008800", json_body.dig("readonly_expired_notice", "contact_phone")

    expired_photo_url = json_body.dig("mistakes", 0, "source_photo", "signed_url")
    assert expired_photo_url.present?
    get expired_photo_url
    assert_response :ok
    assert_equal VALID_PNG, response.body.b
  end

  private

  def build_png(filename = "mistake.png")
    Rack::Test::UploadedFile.new(StringIO.new(VALID_PNG), "image/png", true, original_filename: filename)
  end

  def setup_mistake_fixture
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800008800")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800008809")

    class_g3 = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    class_g1 = campus_a.school_classes.create!(school_name: "实验小学", grade: 1, class_number: 1)
    group_a = campus_a.care_groups.create!(name: "综合辅导组", grade_band_description: "1-6年级")
    group_b = campus_b.care_groups.create!(name: "分校晚托组", grade_band_description: "1-6年级")

    manager = User.create!(phone_number: "13800009110", display_name: "王店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800009111", care_group: group_a
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800009112", care_group: group_b
    )

    stu_grade3 = Student.create!(
      campus: campus_a, school_class: class_g3, care_group: group_a,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 20.days
    )
    stu_grade1 = Student.create!(
      campus: campus_a, school_class: class_g1, care_group: group_a,
      full_name: "周小芽", nickname: "小芽", grade: 1, care_expires_on: Date.current + 20.days
    )

    mom = User.create!(phone_number: "13800009121", display_name: "乐乐妈妈")
    mom.user_roles.create!(role: User::PARENT, active: true)
    other_parent = User.create!(phone_number: "13800009122", display_name: "无关家长")
    other_parent.user_roles.create!(role: User::PARENT, active: true)

    ParentStudentBinding.create!(student: stu_grade3, user: mom, relation_label: "妈妈", is_primary: true)

    {
      campus_a: campus_a,
      group_a: group_a,
      stu_grade3: stu_grade3,
      stu_grade1: stu_grade1,
      manager_token: login_as_phone("13800009110"),
      tutor_a_token: login_as_phone("13800009111"),
      tutor_b_token: login_as_phone("13800009112"),
      mom_token: login_as_phone("13800009121"),
      other_parent_token: login_as_phone("13800009122")
    }
  end
end
