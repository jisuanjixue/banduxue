require "test_helper"

class AiGatewayAndSchoolHomeworkListTest < ActionDispatch::IntegrationTest
  VALID_PNG = WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES

  test "health endpoint and AiGateway expose deterministic fake adapter, 15s timeout contract, and OpenAI-compatible config" do
    get "/api/v1/health"
    assert_response :ok
    assert_equal "fake", json_body["ai_adapter"]
    assert_equal 15, json_body["ai_timeout_seconds"]

    # 1) Voice transcription (SenseVoiceSmall contract)
    voice = AiGateway.transcribe_voice(
      audio_bytes: "FAKE_AUDIO_BYTES",
      filename: "comment.mp3",
      content_type: "audio/mpeg",
      context: { student_nickname: "乐乐", grade: 3 }
    )
    assert voice[:text].present?
    assert_equal "fake", voice[:adapter]

    # 2) Study image visual analysis (Qwen2.5-VL contract)
    vision = AiGateway.analyze_study_images(
      task: :extract_homework_list,
      images: [ { bytes: VALID_PNG, content_type: "image/png", filename: "blackboard.png" } ],
      context: { school_class_name: "实验小学3年级2班", grade: 3 }
    )
    assert_kind_of Array, vision[:items]
    assert vision[:items].size >= 2
    assert vision[:items].all? { |item| item[:subject].present? && item[:title].present? && item[:estimated_minutes].to_i > 0 }

    # 3) Educational text composition (Qwen / DeepSeek contract)
    composed = AiGateway.compose_educational_content(
      task: :daily_report,
      prompt: "整理今日学情日报",
      context: { student_nickname: "乐乐", grade: 3 }
    )
    assert composed[:content].present?
    assert_kind_of Hash, composed[:data]

    # 4) Deterministic timeout and error simulation hooks on FakeAdapter
    AiGateway.adapter.simulate_timeout!(:analyze_study_images)
    assert_raises(AiGateway::TimeoutError) do
      AiGateway.analyze_study_images(
        task: :extract_homework_list,
        images: [ { bytes: VALID_PNG, content_type: "image/png", filename: "blackboard.png" } ]
      )
    end

    AiGateway.adapter.simulate_error!(:compose_educational_content, message: "上游推理节点繁忙")
    err = assert_raises(AiGateway::Error) do
      AiGateway.compose_educational_content(task: :daily_report, prompt: "整理今日学情日报")
    end
    assert_includes err.message, "上游推理节点繁忙"

    # 5) Production OpenAI-compatible adapter enforces 15s hard timeout ceiling and supports cloud + local Ollama endpoints
    cloud_adapter = AiGateway::OpenaiCompatibleAdapter.new(
      base_url: "https://api.siliconflow.cn/v1",
      api_key: "",
      timeout_seconds: 60
    )
    assert_equal "openai_compatible", cloud_adapter.adapter_name
    assert_equal 15, cloud_adapter.timeout_seconds
    assert_raises(AiGateway::ConfigurationError) do
      cloud_adapter.compose_educational_content(task: :daily_report, prompt: "hi")
    end

    ollama_adapter = AiGateway::OpenaiCompatibleAdapter.new(
      base_url: "http://127.0.0.1:11434/v1",
      api_key: "",
      timeout_seconds: 12
    )
    assert_equal 12, ollama_adapter.timeout_seconds
    assert_equal true, ollama_adapter.local_endpoint?
  end

  test "tutor creates and updates a school class homework list and same-class in_care students auto-sync across tutors" do
    fixture = setup_two_campus_fixture
    today = Date.current.iso8601

    # Tutor A queries school class homework list -> sees 2 in_care students (expired & archived excluded)
    get "/api/v1/tutor/school_homework_lists",
      params: { school_class_id: fixture[:class_a1].id, date: today },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal today, json_body["homework_date"]
    assert_equal fixture[:class_a1].id, json_body.dig("selected_school_class", "id")
    assert_equal 2, json_body["synced_in_care_students_count"]
    assert_equal [ fixture[:stu_lele].id, fixture[:stu_haoyu].id ].sort,
      json_body["synced_students"].map { |s| s["id"] }.sort
    assert_equal [], json_body.dig("homework_list", "items")

    # Risky homework text is blocked by WechatGateway content moderation before saving
    post "/api/v1/tutor/school_homework_lists/items",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        subject: "数学",
        title: "违规代写保过广告作业",
        estimated_minutes: 20
      },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # Tutor A manually adds a homework item
    post "/api/v1/tutor/school_homework_lists/items",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        subject: "数学",
        title: "课本 P42 两位数乘两位数竖式计算第 1-8 题",
        estimated_minutes: 25
      },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :created
    math_item_id = json_body.dig("item", "id")
    assert math_item_id.present?
    assert_equal 2, json_body["synced_in_care_students_count"]

    # Another same-campus Tutor B (different care group) appends a Chinese item to the same class list
    post "/api/v1/tutor/school_homework_lists/items",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        subject: "语文",
        title: "第六单元生字词抄写 2 遍并背诵古诗",
        estimated_minutes: 20
      },
      headers: auth_headers(fixture[:tutor_a2_token]),
      as: :json
    assert_response :created
    assert_equal 2, json_body.dig("homework_list", "items").size

    # Both in_care students in class_a1 (across different care groups!) auto-sync the exact 2 items
    [ fixture[:stu_lele], fixture[:stu_haoyu] ].each do |student|
      get "/api/v1/tutor/students/#{student.id}/homework",
        params: { date: today },
        headers: auth_headers(fixture[:tutor_a2_token])
      assert_response :ok
      assert_equal true, json_body["synced_active"]
      assert_equal 2, json_body["items"].size
      assert_equal [ "数学", "语文" ], json_body["items"].map { |i| i["subject"] }
    end

    # Expired student in the same school class does NOT auto-mount today's active homework list
    get "/api/v1/tutor/students/#{fixture[:stu_expired].id}/homework",
      params: { date: today },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal false, json_body["synced_active"]
    assert_equal [], json_body["items"]

    # Deleting an item removes it immediately from all synced students
    delete "/api/v1/tutor/school_homework_lists/items/#{math_item_id}",
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal 1, json_body.dig("homework_list", "items").size

    get "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework",
      params: { date: today },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal [ "语文" ], json_body["items"].map { |i| i["subject"] }

    # Cross-campus Tutor B (Campus B) is strictly blocked from reading/writing Campus A's school class
    get "/api/v1/tutor/school_homework_lists",
      params: { school_class_id: fixture[:class_a1].id, date: today },
      headers: auth_headers(fixture[:tutor_b_token])
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    post "/api/v1/tutor/school_homework_lists/items",
      params: {
        school_class_id: fixture[:class_a1].id,
        subject: "英语",
        title: "跨校区试探写入",
        estimated_minutes: 15
      },
      headers: auth_headers(fixture[:tutor_b_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    # Guest role is strictly forbidden
    get "/api/v1/tutor/school_homework_lists", headers: auth_headers(fixture[:guest_token])
    assert_response :forbidden
  end

  test "tutor parses homework notice photo into AI draft, edits and confirms save, with image and text content safety" do
    fixture = setup_two_campus_fixture
    today = Date.current.iso8601

    # 1) Cross-campus tutor cannot upload/parse photo for Campus A school class
    post "/api/v1/tutor/school_homework_lists/parse_photo",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        file: build_uploaded_png("blackboard_notice.png")
      },
      headers: auth_headers(fixture[:tutor_b_token])
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    # 2) Unsafe notice image is rejected BEFORE MediaAsset or ActiveStorage::Blob creation
    unsafe_file = Rack::Test::UploadedFile.new(
      StringIO.new("UNSAFE_IMAGE_BYTES"),
      "image/png",
      true,
      original_filename: "unsafe_notice.png"
    )
    assert_no_difference [ "MediaAsset.count", "ActiveStorage::Blob.count" ] do
      post "/api/v1/tutor/school_homework_lists/parse_photo",
        params: {
          school_class_id: fixture[:class_a1].id,
          homework_date: today,
          file: unsafe_file
        },
        headers: auth_headers(fixture[:tutor_a1_token])
    end
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # 3) Safe notice image whose AI-extracted text hits blocked terms is rejected AFTER image check + AI call
    post "/api/v1/tutor/school_homework_lists/parse_photo",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        file: build_uploaded_png("risky_text_notice.png")
      },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]
    assert_equal "risky_content", json_body.dig("details", "label")
    assert AiGateway.adapter.calls.any? { |c| c[:method] == :analyze_study_images }

    # 4) Safe notice photo parses into structured draft_items (NOT persisted until tutor confirms)
    post "/api/v1/tutor/school_homework_lists/parse_photo",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        file: build_uploaded_png("blackboard_grade3.png")
      },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal "parsed", json_body["ai_status"]
    assert_equal false, json_body["fallback_to_manual"]
    media_id = json_body["source_media_asset_id"]
    assert media_id.present?
    draft_items = json_body["draft_items"]
    assert draft_items.size >= 2

    # Confirm draft is NOT yet persisted before tutor review & confirmation
    get "/api/v1/tutor/school_homework_lists",
      params: { school_class_id: fixture[:class_a1].id, date: today },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal [], json_body.dig("homework_list", "items")

    # 5) Tutor edits draft items (updates first title, keeps second, adds custom manual item) and confirms save
    confirmed_items = [
      {
        subject: draft_items[0]["subject"],
        title: "修改后：数学竖式计算第 1-6 题并验算",
        estimated_minutes: 30,
        source: "ai_ocr"
      },
      {
        subject: "习惯与阅读",
        title: "课外阅读 15 分钟并做好词摘抄",
        estimated_minutes: 15,
        source: "manual"
      }
    ]

    put "/api/v1/tutor/school_homework_lists",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        source_media_asset_id: media_id,
        mode: "replace",
        items: confirmed_items
      },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :ok
    assert_equal media_id, json_body.dig("homework_list", "source_media_asset_id")
    assert_equal 2, json_body.dig("homework_list", "items").size
    assert_equal "ai_ocr", json_body.dig("homework_list", "items", 0, "source")
    assert_equal "manual", json_body.dig("homework_list", "items", 1, "source")

    # Both same-class in_care students immediately see the confirmed homework items
    get "/api/v1/tutor/students/#{fixture[:stu_haoyu].id}/homework",
      params: { date: today },
      headers: auth_headers(fixture[:tutor_a2_token])
    assert_response :ok
    assert_equal [ "修改后：数学竖式计算第 1-6 题并验算", "课外阅读 15 分钟并做好词摘抄" ],
      json_body["items"].map { |i| i["title"] }

    # 6) Appending additional items keeps existing items intact
    put "/api/v1/tutor/school_homework_lists",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        mode: "append",
        items: [ { subject: "英语", title: "听写本单元 10 个核心单词", estimated_minutes: 15, source: "ai_ocr" } ]
      },
      headers: auth_headers(fixture[:tutor_a2_token]),
      as: :json
    assert_response :ok
    assert_equal 3, json_body.dig("homework_list", "items").size

    # 7) Invalid save mode and linking student-private media as class notice photo are rejected
    put "/api/v1/tutor/school_homework_lists",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        mode: "typo_mode",
        items: [ { subject: "数学", title: "测试条目", estimated_minutes: 15 } ]
      },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_save_mode", json_body["code"]

    post "/api/v1/media_assets",
      params: { file: build_uploaded_png("student_mistake.png"), category: "mistake", student_id: fixture[:stu_lele].id },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :created
    student_media_id = json_body.dig("media_asset", "id")

    put "/api/v1/tutor/school_homework_lists",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        source_media_asset_id: student_media_id,
        mode: "append",
        items: [ { subject: "数学", title: "附加作业", estimated_minutes: 10 } ]
      },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_source_media", json_body["code"]
  end

  test "AiGateway timeout or failure during photo parsing falls back smoothly without blocking manual entry" do
    fixture = setup_two_campus_fixture
    today = Date.current.iso8601

    # Simulate 15s hard timeout on vision analysis
    AiGateway.adapter.simulate_timeout!(:analyze_study_images)
    post "/api/v1/tutor/school_homework_lists/parse_photo",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        file: build_uploaded_png("blackboard_slow.png")
      },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal "ai_fallback", json_body["ai_status"]
    assert_equal "timeout", json_body["fallback_reason"]
    assert_equal true, json_body["fallback_to_manual"]
    assert_equal [], json_body["draft_items"]
    assert json_body["source_media_asset_id"].present?
    assert_includes json_body["message"], "超时"

    # Simulate generic AI service error
    AiGateway.adapter.reset_simulations!
    AiGateway.adapter.simulate_error!(:analyze_study_images, message: "开源视觉节点临时繁忙")
    post "/api/v1/tutor/school_homework_lists/parse_photo",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        file: build_uploaded_png("blackboard_err.png")
      },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal "ai_fallback", json_body["ai_status"]
    assert_equal "error", json_body["fallback_reason"]
    assert_equal true, json_body["fallback_to_manual"]
    assert_equal [], json_body["draft_items"]
    assert json_body["message"].present?

    # Tutor is completely unblocked and immediately adds a manual item
    post "/api/v1/tutor/school_homework_lists/items",
      params: {
        school_class_id: fixture[:class_a1].id,
        homework_date: today,
        subject: "数学",
        title: "手动兜底录入：口算题卡第 18 页",
        estimated_minutes: 15
      },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :created
    assert_equal 1, json_body.dig("homework_list", "items").size
  end

  private

  def build_uploaded_png(filename = "notice.png")
    Rack::Test::UploadedFile.new(
      StringIO.new(VALID_PNG),
      "image/png",
      true,
      original_filename: filename
    )
  end

  def setup_two_campus_fixture
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800009000")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800009009")

    class_a1 = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    class_a2 = campus_a.school_classes.create!(school_name: "实验小学", grade: 1, class_number: 3)
    class_b1 = campus_b.school_classes.create!(school_name: "东门小学", grade: 4, class_number: 1)

    group_a1 = campus_a.care_groups.create!(name: "中高年级一组", grade_band_description: "3-6年级")
    group_a2 = campus_a.care_groups.create!(name: "中高年级二组", grade_band_description: "3-6年级")
    group_b1 = campus_b.care_groups.create!(name: "分校晚托组", grade_band_description: "1-6年级")

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800009101", care_group: group_a1
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "周老师", phone_number: "13800009102", care_group: group_a2
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800009103", care_group: group_b1
    )

    stu_lele = Student.create!(
      campus: campus_a, school_class: class_a1, care_group: group_a1,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 20.days
    )
    stu_haoyu = Student.create!(
      campus: campus_a, school_class: class_a1, care_group: group_a2,
      full_name: "林浩宇", nickname: "浩宇", grade: 3, care_expires_on: Date.current + 10.days
    )
    stu_expired = Student.create!(
      campus: campus_a, school_class: class_a1, care_group: group_a1,
      full_name: "赵过期", nickname: "过期", grade: 3, care_expires_on: Date.current - 2.days
    )
    stu_archived = Student.create!(
      campus: campus_a, school_class: class_a1, care_group: group_a1,
      full_name: "吴归档", nickname: "归档", grade: 3, care_expires_on: Date.current + 20.days
    )
    stu_archived.archive!

    {
      campus_a: campus_a,
      campus_b: campus_b,
      class_a1: class_a1,
      class_a2: class_a2,
      class_b1: class_b1,
      stu_lele: stu_lele,
      stu_haoyu: stu_haoyu,
      stu_expired: stu_expired,
      stu_archived: stu_archived,
      tutor_a1_token: login_as_phone("13800009101"),
      tutor_a2_token: login_as_phone("13800009102"),
      tutor_b_token: login_as_phone("13800009103"),
      guest_token: login_as_phone("13900009199")
    }
  end
end
