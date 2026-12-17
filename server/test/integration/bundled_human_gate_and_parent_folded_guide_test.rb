require "test_helper"

class BundledHumanGateAndParentFoldedGuideTest < ActionDispatch::IntegrationTest
  test "daily report confirm_send atomically releases bundled guide cards with inline edits, hides drafts from parents until release, and sends only 1 WeChat push" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 18, min: 45) do
      fixture = setup_bundled_gate_fixture(today: today)
      student = fixture[:stu_a1]

      # Create an ordinary mistake + a Top-3 recurring mistake on today's report date
      m1_id = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数乘两位数" ],
        question_summary: "24 × 15 误算为 240",
        cause_diagnosis: "十位对齐漏加进位",
        recorded_date: today
      )
      m2_id = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "长方形面积计算" ],
        question_summary: "36 × 12 误算为 360",
        cause_diagnosis: "部分积末位对齐错误",
        recorded_date: today
      )

      # Ensure both mistakes have unpublished guide cards (one AI draft, one ai_fallback)
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      assert_equal "draft", json_body.dig("guide_card", "status")

      AiGateway.adapter.simulate_timeout!(:socratic_guide_card)
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m2_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      assert_equal "ai_fallback", json_body.dig("guide_card", "status")

      # Mark m1 corrected_on_site so parent sees gentle review progress label
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/status",
        params: { status: "corrected_on_site" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      # Before confirmation: Parent Mistake Book hides draft/fallback guide cards, and direct GET guide_card returns 403!
      get "/api/v1/parent/students/#{student.id}/mistakes",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      assert_nil json_body["mistakes"].find { |m| m["id"] == m1_id }["guide_card"]
      assert_nil json_body["mistakes"].find { |m| m["id"] == m2_id }["guide_card"]

      get "/api/v1/parent/students/#{student.id}/mistakes/#{m1_id}",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      assert_nil json_body.dig("mistake", "guide_card")

      get "/api/v1/parent/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        headers: auth_headers(fixture[:mom_token])
      assert_response :forbidden
      assert_equal "guide_card_not_published", json_body["code"]

      get "/api/v1/parent/students/#{student.id}/mistakes/#{m2_id}/guide_card",
        headers: auth_headers(fixture[:mom_token])
      assert_response :forbidden
      assert_equal "guide_card_not_published", json_body["code"]

      # Tutor opens DailyReport drawer and sees bundled_guide_cards collapsible preview list
      get "/api/v1/staff/students/#{student.id}/daily_report",
        params: { date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      bundled = json_body["bundled_guide_cards"]
      assert_equal 2, bundled.size
      assert_equal [ m1_id, m2_id ], bundled.map { |b| b["mistake_id"] }

      # Moderation guard rejects unsafe inline guide card edit without publishing DailyReport or cards
      post "/api/v1/staff/students/#{student.id}/daily_report/confirm_send",
        params: {
          report_date: today.iso8601,
          ai_highlight: "今日计算专注度提升明显，能主动列竖式验算。",
          ai_detail: "完成两位数乘法错题梳理，十位对齐步骤更扎实。",
          ai_advice: "回家请让孩子先口头复述竖式对齐规则。",
          guide_card_edits: [
            {
              mistake_record_id: m1_id,
              step1_focus: "违规代写保过广告引导词"
            }
          ]
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "content_safety_rejected", json_body["code"]
      assert_equal "draft", MistakeGuideCard.find_by!(mistake_record_id: m1_id).status

      # Valid bundled confirm_send! locks guide card snapshots (with inline edit on m1) + sends ONLY 1 DailyReport push!
      WechatGateway.adapter.sent_template_messages.clear
      edited_step1 = "打包抽检微调：先请学员用荧光笔标出 15 十位上的 1 代表 10。"
      edited_answer = "核对答案：24 × 15 = 360（先算 24×5=120，再算 24×10=240）。"

      post "/api/v1/staff/students/#{student.id}/daily_report/confirm_send",
        params: {
          report_date: today.iso8601,
          ai_highlight: "今日计算专注度提升明显，能主动列竖式验算。",
          ai_detail: "完成两位数乘法错题梳理，十位对齐步骤更扎实。",
          ai_advice: "回家请让学员先口头复述竖式对齐规则。",
          guide_card_edits: [
            {
              mistake_record_id: m1_id,
              step1_focus: edited_step1,
              folded_answer: edited_answer
            }
          ]
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "sent", json_body.dig("daily_report", "status")
      assert_equal 2, json_body["published_guide_card_count"]

      # Verify FakeWechatAdapter received ONLY 1 notification for the existing DailyReport channel (zero extra guide pushes)
      assert_equal 1, WechatGateway.adapter.sent_template_messages.size
      push = WechatGateway.adapter.sent_template_messages.first
      assert_equal "banduxue_daily_report_notice", push[:template_id]

      # Parent Mistake Book & direct guide_card endpoint now return published 3-step guide cards with folded answer
      get "/api/v1/parent/students/#{student.id}/mistakes",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      parent_m1 = json_body["mistakes"].find { |m| m["id"] == m1_id }
      parent_m2 = json_body["mistakes"].find { |m| m["id"] == m2_id }

      assert_equal "已订正 · 待复测验证", parent_m1["review_progress_label"]
      assert_not parent_m1.key?("overdue_days")
      assert_not parent_m1.key?("manual_notes")
      assert_not parent_m1.key?("ai_summary")

      gc1 = parent_m1["guide_card"]
      assert_not_nil gc1
      assert_equal "published", gc1["status"]
      assert_equal "daily_report", gc1["published_via"]
      assert_equal edited_step1, gc1["step1_focus"]
      assert gc1["step2_hint"].present?
      assert gc1["step3_mini_check"].present?
      assert_equal edited_answer, gc1["folded_answer"]
      assert_equal true, gc1["answer_default_folded"]
      assert_not gc1.key?("fallback_reason")
      assert_not gc1.key?("cache_hit")
      assert_not gc1.key?("content_hash")

      gc2 = parent_m2["guide_card"]
      assert_not_nil gc2
      assert_equal "published", gc2["status"]
      assert_equal true, gc2["answer_default_folded"]

      get "/api/v1/parent/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      assert_equal gc1["id"], json_body.dig("guide_card", "id")
      assert_equal true, json_body.dig("guide_card", "answer_default_folded")

      # Parent DailyReport also reflects published_guide_card_count without extra L3 leakage
      get "/api/v1/parent/students/#{student.id}/daily_reports",
        params: { date: today.iso8601 },
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      assert_equal "sent", json_body.dig("report", "status")
    end
  end

  test "practice_sheet confirm_publish releases linked guide cards atomically with inline edits and at most 1 consolidated WeChat push" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 0) do
      fixture = setup_bundled_gate_fixture(today: today)
      student = fixture[:stu_a1]

      m1_id = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "语文",
        knowledge_tags: [ "3年级语文", "修改病句" ],
        question_summary: "“同学们陆续走进教室，首先第一个发言的是班长。”未删除重复词。",
        cause_diagnosis: "语病辨析：语义重复",
        recorded_date: today - 2.days
      )
      m2_id = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "周长计算" ],
        question_summary: "长 8 厘米、宽 5 厘米的长方形周长只算了一次长+宽。",
        cause_diagnosis: "公式遗忘：长方形周长漏乘 2",
        recorded_date: today - 1.day
      )

      post "/api/v1/staff/students/#{student.id}/practice_sheets",
        params: { mistake_ids: [ m1_id, m2_id ], question_count: 5, practice_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      sheet_id = json_body.dig("practice_sheet", "id")
      assert_equal false, json_body.dig("practice_sheet", "is_published")
      assert_equal 2, json_body.dig("practice_sheet", "bundled_guide_cards_summary", "total_count")
      assert_equal 2, json_body.dig("practice_sheet", "bundled_guide_cards_summary", "draft_count")

      # Before PracticeSheet publish confirmation: parent CANNOT view either guide card!
      [ m1_id, m2_id ].each do |mid|
        get "/api/v1/parent/students/#{student.id}/mistakes/#{mid}/guide_card",
          headers: auth_headers(fixture[:mom_token])
        assert_response :forbidden
        assert_equal "guide_card_not_published", json_body["code"]
      end

      # Unrelated student/campus staff rejected (403)
      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/confirm_publish",
        headers: auth_headers(fixture[:tutor_b_token]),
        as: :json
      assert_response :forbidden

      # Parent rejected (403)
      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/confirm_publish",
        headers: auth_headers(fixture[:mom_token]),
        as: :json
      assert_response :forbidden

      # Tutor confirms & publishes PracticeSheet with inline guide card refinement -> 1 single consolidated push!
      WechatGateway.adapter.sent_template_messages.clear
      refined_step2 = "第二步微调：先找找“首先”和“第一个”是不是在说同一件事。"
      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/confirm_publish",
        params: {
          guide_card_edits: [
            { mistake_record_id: m1_id, step2_hint: refined_step2 }
          ]
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal true, json_body.dig("practice_sheet", "is_published")
      assert_equal 2, json_body["published_guide_card_count"]
      assert_equal 2, json_body.dig("practice_sheet", "bundled_guide_cards_summary", "published_count")

      assert_equal 1, WechatGateway.adapter.sent_template_messages.size
      assert_equal "banduxue_practice_sheet_notice", WechatGateway.adapter.sent_template_messages.first[:template_id]

      # Repeat publish confirmation is idempotent and sends ZERO duplicate notifications
      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/confirm_publish",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal 0, json_body["published_guide_card_count"]
      assert_equal 1, WechatGateway.adapter.sent_template_messages.size

      # Parent now reads both released cards with `published_via: "practice_sheet"` and default folded answer
      get "/api/v1/parent/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      assert_equal "practice_sheet", json_body.dig("guide_card", "published_via")
      assert_equal refined_step2, json_body.dig("guide_card", "step2_hint")
      assert_equal true, json_body.dig("guide_card", "answer_default_folded")

      # Snapshot locked: Tutor cannot edit published guide card after release
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        params: { step2_hint: "发布后篡改尝试" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "guide_card_already_published", json_body["code"]
    end
  end

  private

  def create_mistake!(student:, token:, subject:, knowledge_tags:, question_summary:, cause_diagnosis:, recorded_date:)
    post "/api/v1/staff/students/#{student.id}/mistakes",
      params: {
        subject: subject,
        knowledge_tags: knowledge_tags,
        question_summary: question_summary,
        cause_diagnosis: cause_diagnosis,
        recorded_date: recorded_date.iso8601
      },
      headers: auth_headers(token),
      as: :json
    assert_response :created
    json_body.dig("mistake", "id")
  end

  def setup_bundled_gate_fixture(today: Date.current)
    campus_a = Campus.create!(name: "阳光总校", address: "学府路10号", contact_phone: "010-88881111")
    campus_b = Campus.create!(name: "星河分校", address: "科苑路20号", contact_phone: "010-88882222")

    class_a = SchoolClass.create!(campus: campus_a, school_name: "第一小学", grade: 3, class_number: 1)
    class_b = SchoolClass.create!(campus: campus_b, school_name: "星河小学", grade: 3, class_number: 2)

    group_a = CareGroup.create!(campus: campus_a, name: "阳光三年级晚托组")
    group_b = CareGroup.create!(campus: campus_b, name: "星河三年级晚托组")

    tutor_a = User.create!(phone_number: "13800150001", display_name: "王老师", wechat_openid: "openid_ta_bg")
    tutor_a.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor_a, campus: campus_a, care_group: group_a, tutor_name: "王老师", phone_number: tutor_a.phone_number, active: true)
    group_a.update!(lead_tutor_user: tutor_a)

    tutor_b = User.create!(phone_number: "13800150002", display_name: "赵老师", wechat_openid: "openid_tb_bg")
    tutor_b.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor_b, campus: campus_b, care_group: group_b, tutor_name: "赵老师", phone_number: tutor_b.phone_number, active: true)
    group_b.update!(lead_tutor_user: tutor_b)

    stu_a1 = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "陈思远",
      nickname: "思思",
      grade: 3,
      care_expires_on: today + 60.days
    )

    mom = User.create!(phone_number: "13911115555", display_name: "思思妈妈", wechat_openid: "openid_mom_bg")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_a1, user: mom, relation_label: "妈妈", is_primary: true)

    {
      stu_a1: stu_a1,
      tutor_a_token: login_as_phone(tutor_a.phone_number),
      tutor_b_token: login_as_phone(tutor_b.phone_number),
      mom_token: login_as_phone(mom.phone_number)
    }
  end
end
