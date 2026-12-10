require "test_helper"

class PracticeSheetsAndBatchMasteryTest < ActionDispatch::IntegrationTest
  test "tutor selects 1..10 mistakes and 5..10 question count to generate variant questions and a valid multi-page A4 PDF with Chinese font and separate answer key stored privately" do
    fixture = setup_practice_sheet_fixture
    today = Date.current.iso8601
    m1, m2 = fixture[:g3_mistakes]
    other_stu_mistake = fixture[:g1_mistake]

    # 1) Input validation boundaries: 0 mistakes, >10 mistakes, foreign mistake, question_count outside 5..10
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [] },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_mistake_selection", json_body["code"]

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: (1..11).to_a },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_mistake_selection", json_body["code"]

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m1.id, other_stu_mistake.id ] },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_mistake_selection", json_body["code"]

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m1.id ], question_count: 4 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_question_count", json_body["code"]

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m1.id ], question_count: 11 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_question_count", json_body["code"]

    # 2) Valid request with default question_count (6) generates structured variant questions + private A4 PDF
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m1.id, m2.id ], practice_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    sheet = json_body["practice_sheet"]
    assert_equal "ready", sheet["status"]
    assert_equal 6, sheet["question_count"]
    assert_equal [ m1.id, m2.id ], sheet["source_mistake_ids"]
    assert_equal 6, sheet["questions"].size
    assert_equal false, sheet["all_source_mistakes_mastered"]

    first_q = sheet["questions"].first
    assert_equal 1, first_q["index"]
    assert first_q["subject"].present?
    assert first_q["knowledge_tag"].present?
    assert first_q["prompt"].present?
    assert first_q["answer"].present?
    assert first_q["explanation"].present?

    pdf_file = sheet["pdf_file"]
    assert_not_nil pdf_file
    assert_equal false, pdf_file["storage_public"]
    assert_equal "application/pdf", pdf_file["content_type"]
    assert_equal 900, pdf_file["expires_in_seconds"]
    assert_operator pdf_file["byte_size"], :>, 1000
    assert pdf_file["signed_url"].present?

    # 3) Download signed PDF binary and verify A4 geometry, multi-page answer key separation, and embedded CJK font
    get pdf_file["signed_url"]
    assert_response :ok
    pdf_bytes = response.body.b
    assert pdf_bytes.start_with?("%PDF-1."), "Expected valid PDF header"
    assert_includes pdf_bytes[-64..], "%%EOF", "Expected valid PDF trailer"
    assert_includes pdf_bytes, "595.28", "Expected A4 width (595.28pt) MediaBox"
    assert_includes pdf_bytes, "841.89", "Expected A4 height (841.89pt) MediaBox"
    page_count = pdf_bytes.scan(%r{/Type\s*/Page\b}).size
    assert_operator page_count, :>=, 2, "Expected at least 2 pages (questions + separate answer key page)"
    assert_includes pdf_bytes, "/FontFile2", "Expected embedded TrueType CJK font program for Chinese glyph rendering"
    assert_includes pdf_bytes, "/ToUnicode", "Expected ToUnicode CMap for lossless Chinese text encoding"
    assert_includes pdf_bytes.downcase, "4f348bfb5b66", "Expected UTF-16BE Chinese brand metadata (伴读学)"

    # 4) Staff list & detail show return the persisted PracticeSheet cleanly
    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal 1, json_body["practice_sheets"].size
    assert_equal sheet["id"], json_body.dig("practice_sheets", 0, "id")

    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets/#{sheet['id']}",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal sheet["id"], json_body.dig("practice_sheet", "id")
    assert_equal 6, json_body.dig("practice_sheet", "questions").size

    # 5) Custom question_count=8 generates exactly 8 variant questions
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m1.id ], question_count: 8, practice_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    assert_equal 8, json_body.dig("practice_sheet", "question_count")
    assert_equal 8, json_body.dig("practice_sheet", "questions").size

    # 6) Private PDF media privacy: cross-campus Tutor B, bound Parent (teacher answer key!), and unrelated Parent cannot sign the PDF asset
    pdf_asset_id = sheet["pdf_media_asset_id"]
    get "/api/v1/media_assets/#{pdf_asset_id}/signed_url",
      headers: auth_headers(fixture[:tutor_b_token])
    assert_response :forbidden
    assert_equal "media_access_denied", json_body["code"]

    get "/api/v1/media_assets/#{pdf_asset_id}/signed_url",
      headers: auth_headers(fixture[:mom_token])
    assert_response :forbidden
    assert_equal "media_access_denied", json_body["code"]

    get "/api/v1/media_assets/#{pdf_asset_id}/signed_url",
      headers: auth_headers(fixture[:other_parent_token])
    assert_response :forbidden
    assert_equal "media_access_denied", json_body["code"]
  end

  test "AI timeout transitions practice sheet to failed with retry support, batch_master atomically updates all linked mistakes to mastered, and expired or cross-campus writes are blocked" do
    fixture = setup_practice_sheet_fixture
    today = Date.current.iso8601
    m1, m2, m3 = fixture[:g3_mistakes]

    # 1) AI timeout -> failed status with can_retry: true and no PDF persisted
    AiGateway.adapter.simulate_timeout!(:compose_educational_content)
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m1.id, m2.id ], question_count: 5, practice_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    failed_sheet_id = json_body.dig("practice_sheet", "id")
    assert_equal "failed", json_body.dig("practice_sheet", "status")
    assert_equal "ai_timeout", json_body.dig("practice_sheet", "error_code")
    assert_equal true, json_body.dig("practice_sheet", "can_retry")
    assert_nil json_body.dig("practice_sheet", "pdf_file")

    # Cannot batch_master a failed sheet
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets/#{failed_sheet_id}/batch_master",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "sheet_not_ready", json_body["code"]

    # 2) Clear timeout and retry -> transitions cleanly to ready with private A4 PDF
    AiGateway.adapter.reset_simulations!
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets/#{failed_sheet_id}/retry",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "ready", json_body.dig("practice_sheet", "status")
    assert_equal 5, json_body.dig("practice_sheet", "questions").size
    assert json_body.dig("practice_sheet", "pdf_file", "signed_url").present?

    # Retrying an already-ready sheet is rejected
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets/#{failed_sheet_id}/retry",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "sheet_not_retryable", json_body["code"]

    # 3) Unsafe AI variant content is blocked by WechatGateway moderation before PDF creation
    AiGateway.adapter.stub_response(
      :compose_educational_content,
      {
        content: "{}",
        data: {
          questions: (1..5).map do |i|
            {
              index: i,
              subject: "数学",
              knowledge_tag: "测试",
              prompt: "违规代写保过广告题目 #{i}",
              answer: "10",
              explanation: "解析"
            }
          end
        }
      }
    )
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m1.id ], question_count: 5, practice_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    assert_equal "failed", json_body.dig("practice_sheet", "status")
    assert_equal "content_safety", json_body.dig("practice_sheet", "error_code")
    assert_nil json_body.dig("practice_sheet", "pdf_media_asset_id")
    AiGateway.adapter.reset_simulations!

    # 4) Atomic batch_master updates ONLY linked mistakes (m1, m2) to mastered and records actor & timestamp
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets/#{failed_sheet_id}/batch_master",
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    assert_equal 2, json_body["mastered_count"]
    assert_equal true, json_body.dig("practice_sheet", "all_source_mistakes_mastered")
    assert_equal "王店长", json_body.dig("practice_sheet", "mastered_by_name")
    assert json_body.dig("practice_sheet", "mastered_at").present?

    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/mistakes",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    by_id = json_body["mistakes"].index_by { |m| m["id"] }
    assert_equal "mastered", by_id.dig(m1.id, "status")
    assert_equal "王店长", by_id.dig(m1.id, "status_updated_by_name")
    assert_equal "mastered", by_id.dig(m2.id, "status")
    assert_equal "pending_correction", by_id.dig(m3.id, "status")

    # Already-mastered mistakes cannot be selected to generate a new PracticeSheet
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m1.id ] },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_mistake_selection", json_body["code"]

    # Short AI response (< requested question_count) transitions cleanly to failed instead of mismatching count
    AiGateway.adapter.stub_response(
      :compose_educational_content,
      {
        content: "{}",
        data: {
          questions: (1..5).map do |i|
            { index: i, subject: "语文", knowledge_tag: "古诗", prompt: "题目 #{i}", answer: "答案 #{i}", explanation: "解析" }
          end
        }
      }
    )
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m3.id ], question_count: 8, practice_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    assert_equal "failed", json_body.dig("practice_sheet", "status")
    AiGateway.adapter.reset_simulations!

    # 5) Cross-campus Tutor B and Parent are strictly forbidden
    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      headers: auth_headers(fixture[:tutor_b_token])
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets/#{failed_sheet_id}/batch_master",
      headers: auth_headers(fixture[:tutor_b_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m1.id ] },
      headers: auth_headers(fixture[:mom_token]),
      as: :json
    assert_response :forbidden
    assert_equal "forbidden_role", json_body["code"]

    # 6) Expired student blocks new PracticeSheet creation & batch_master while keeping read access
    fixture[:stu_grade3].update!(care_expires_on: Date.current - 2.days)

    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets/#{failed_sheet_id}",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets",
      params: { mistake_ids: [ m3.id ] },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/practice_sheets/#{failed_sheet_id}/batch_master",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]
  end

  private

  def setup_practice_sheet_fixture
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800008800")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800008809")

    class_g3 = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    class_g1 = campus_a.school_classes.create!(school_name: "实验小学", grade: 1, class_number: 1)
    group_a = campus_a.care_groups.create!(name: "综合辅导组", grade_band_description: "1-6年级")
    group_b = campus_b.care_groups.create!(name: "分校晚托组", grade_band_description: "1-6年级")

    manager = User.create!(phone_number: "13800009210", display_name: "王店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800009211", care_group: group_a
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800009212", care_group: group_b
    )
    tutor_a = User.find_by!(phone_number: "13800009211")

    stu_grade3 = Student.create!(
      campus: campus_a, school_class: class_g3, care_group: group_a,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 20.days
    )
    stu_grade1 = Student.create!(
      campus: campus_a, school_class: class_g1, care_group: group_a,
      full_name: "周小芽", nickname: "小芽", grade: 1, care_expires_on: Date.current + 20.days
    )

    mom = User.create!(phone_number: "13800009221", display_name: "乐乐妈妈")
    mom.user_roles.create!(role: User::PARENT, active: true)
    other_parent = User.create!(phone_number: "13800009222", display_name: "无关家长")
    other_parent.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_grade3, user: mom, relation_label: "妈妈", is_primary: true)

    now = Time.current
    m1 = MistakeRecord.create!(
      campus: campus_a, student: stu_grade3, recorded_date: Date.current, grade: 3,
      subject: "数学",
      question_summary: "38 × 26 竖式计算漏加进位 4，错算成 948。",
      knowledge_tags: [ "三年级数学", "两位数乘两位数", "连续进位乘法" ],
      cause_diagnosis: "进位小数字未标记导致十位漏加",
      status: MistakeRecord::STATUS_PENDING,
      status_updated_at: now, status_updated_by_user: tutor_a,
      source: MistakeRecord::SOURCE_AI_VISION,
      created_by_user: tutor_a, updated_by_user: tutor_a
    )
    m2 = MistakeRecord.create!(
      campus: campus_a, student: stu_grade3, recorded_date: Date.current, grade: 3,
      subject: "数学",
      question_summary: "长方形菜地一面靠墙围篱笆，长 12 米宽 8 米，误套用周长公式算成 40 米。",
      knowledge_tags: [ "三年级数学", "长方形周长变式", "靠墙围篱笆" ],
      cause_diagnosis: "审题忽略“一面靠墙”与“至少”条件",
      status: MistakeRecord::STATUS_CORRECTED,
      status_updated_at: now, status_updated_by_user: tutor_a,
      source: MistakeRecord::SOURCE_AI_VISION,
      created_by_user: tutor_a, updated_by_user: tutor_a
    )
    m3 = MistakeRecord.create!(
      campus: campus_a, student: stu_grade3, recorded_date: Date.current, grade: 3,
      subject: "语文",
      question_summary: "古诗默写“孤帆远影碧空尽”中“孤”误写成“狐”。",
      knowledge_tags: [ "三年级语文", "古诗易错字" ],
      cause_diagnosis: "形近字偏旁混淆",
      status: MistakeRecord::STATUS_PENDING,
      status_updated_at: now, status_updated_by_user: tutor_a,
      source: MistakeRecord::SOURCE_MANUAL,
      created_by_user: tutor_a, updated_by_user: tutor_a
    )
    g1_mistake = MistakeRecord.create!(
      campus: campus_a, student: stu_grade1, recorded_date: Date.current, grade: 1,
      subject: "数学",
      question_summary: "17 + 8 错算为 24。",
      knowledge_tags: [ "一年级数学", "20以内进位加法" ],
      cause_diagnosis: "个位满十忘记进一",
      status: MistakeRecord::STATUS_PENDING,
      status_updated_at: now, status_updated_by_user: tutor_a,
      source: MistakeRecord::SOURCE_MANUAL,
      created_by_user: tutor_a, updated_by_user: tutor_a
    )

    {
      campus_a: campus_a,
      stu_grade3: stu_grade3,
      stu_grade1: stu_grade1,
      g3_mistakes: [ m1, m2, m3 ],
      g1_mistake: g1_mistake,
      manager_token: login_as_phone("13800009210"),
      tutor_a_token: login_as_phone("13800009211"),
      tutor_b_token: login_as_phone("13800009212"),
      mom_token: login_as_phone("13800009221"),
      other_parent_token: login_as_phone("13800009222")
    }
  end
end
