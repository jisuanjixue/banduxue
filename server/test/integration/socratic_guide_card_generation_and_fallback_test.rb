require "test_helper"

class SocraticGuideCardGenerationAndFallbackTest < ActionDispatch::IntegrationTest
  test "ordinary single mistake triggers zero AI calls, manual trigger creates editable draft invisible to parents, and enforces role, campus, moderation, and expiry guards" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 18, min: 30) do
      fixture = setup_guide_card_fixture(today: today)
      student = fixture[:stu_a1]

      # 1) Ordinary single mistake (not in Top 3 recurring weak points, not in PracticeSheet) -> ZERO AI call!
      AiGateway.adapter.calls.clear
      m1_id = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "分数的初步认识" ],
        question_summary: "把一根绳子平均分成 4 段，每段占全长的几分之几？误写成 1/3。",
        cause_diagnosis: "审题漏条件：把平均分成的总段数看错",
        recorded_date: today
      )
      assert_empty AiGateway.adapter.calls, "Ordinary single mistake MUST NOT auto-trigger AI guide card generation"

      # Staff Mistake Book & dedicated guide_card GET both show guide_card: nil
      get "/api/v1/staff/students/#{student.id}/mistakes",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      m1_payload = json_body["mistakes"].find { |m| m["id"] == m1_id }
      assert_not_nil m1_payload
      assert_nil m1_payload["guide_card"]

      get "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal m1_id, json_body["mistake_id"]
      assert_nil json_body["guide_card"]

      # 2) Explicit staff manual trigger generates structured 4-part anti-spoiler draft card
      AiGateway.adapter.calls.clear
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created

      card = json_body["guide_card"]
      assert_not_nil card
      assert_equal "draft", card["status"]
      assert_equal "已就绪", card["status_label"]
      assert_equal "v1", card["prompt_version"]
      assert_equal "manual", card["trigger_source"]
      assert_equal false, card["cache_hit"]
      assert_nil card["fallback_reason"]
      assert_equal true, card["answer_default_folded"]
      assert_equal true, card["can_edit"]
      assert_equal false, card["can_retry"]
      assert_equal true, card["cache_eligible"]
      assert_equal false, card["manually_edited"]
      assert card["content_hash"].present?
      assert card["step1_focus"].present?
      assert card["step2_hint"].present?
      assert card["step3_mini_check"].present?
      assert card["folded_answer"].present?
      assert_equal 1, socratic_ai_calls.size

      # Repeat POST on already-ready draft returns existing card idempotently with ZERO extra AI calls
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal card["id"], json_body.dig("guide_card", "id")
      assert_equal 1, socratic_ai_calls.size

      # Attempting to retry a ready `draft` card returns 422 (only `ai_fallback` is retryable)
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card/retry",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "guide_card_not_retryable", json_body["code"]
      assert_equal 1, socratic_ai_calls.size

      # 3) Staff Mistake Book includes guide_card summary/detail for staff
      get "/api/v1/staff/students/#{student.id}/mistakes",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      staff_mistake = json_body["mistakes"].find { |m| m["id"] == m1_id }
      assert_equal "draft", staff_mistake.dig("guide_card", "status")
      assert_equal "已就绪", staff_mistake.dig("guide_card", "status_label")

      # 4) Staff edits 3-step guidance & folded answer (unsafe text rejected by moderation first!)
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        params: {
          step1_focus: "违规代写保过广告引导词",
          step2_hint: card["step2_hint"],
          step3_mini_check: card["step3_mini_check"],
          folded_answer: card["folded_answer"]
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "content_safety_rejected", json_body["code"]

      # Blank required step rejected cleanly
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        params: { step1_focus: "   " },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "invalid_guide_card_content", json_body["code"]

      # Valid edit persists cleanly and keeps answer_default_folded: true
      edited_step1 = "第一步微调：请学员先用彩笔把“平均分成 4 段”圈出来，再数一数总份数。"
      edited_answer = "参考答案微调：每段占全长的 1/4；同类检验答案见小检验提示。"
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        params: {
          step1_focus: edited_step1,
          folded_answer: edited_answer
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "draft", json_body.dig("guide_card", "status")
      assert_equal edited_step1, json_body.dig("guide_card", "step1_focus")
      assert_equal edited_answer, json_body.dig("guide_card", "folded_answer")
      assert_equal true, json_body.dig("guide_card", "answer_default_folded")
      assert_equal true, json_body.dig("guide_card", "manually_edited")
      assert_equal false, json_body.dig("guide_card", "cache_eligible")
      assert_equal false, json_body.dig("guide_card", "can_retry")

      # 5) Draft guide card MUST remain completely omitted/invisible to bound Parent
      get "/api/v1/parent/students/#{student.id}/mistakes",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      parent_m1 = json_body["mistakes"].find { |m| m["id"] == m1_id }
      assert_not_nil parent_m1
      refute parent_m1.key?("guide_card"), "Draft guide_card MUST be completely omitted from parent mistake list"

      get "/api/v1/parent/students/#{student.id}/mistakes/#{m1_id}",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      refute json_body["mistake"].key?("guide_card"), "Draft guide_card MUST be completely omitted from parent mistake detail"

      # 6) Hard 403 guards for Parent, Guest, and cross-campus Tutor B across all staff guide_card endpoints
      [
        [ :get, "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card" ],
        [ :post, "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card" ],
        [ :patch, "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card" ],
        [ :post, "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card/retry" ]
      ].each do |verb, path|
        public_send(verb, path, headers: auth_headers(fixture[:mom_token]), as: :json)
        assert_response :forbidden, "Parent must get 403 on #{verb.upcase} #{path}"
        assert_equal "forbidden_role", json_body["code"]

        public_send(verb, path, headers: auth_headers(fixture[:guest_token]), as: :json)
        assert_response :forbidden, "Guest must get 403 on #{verb.upcase} #{path}"
        assert_equal "guest_access_denied", json_body["code"]

        public_send(verb, path, headers: auth_headers(fixture[:tutor_b_token]), as: :json)
        assert_response :forbidden, "Cross-campus Tutor B must get 403 on #{verb.upcase} #{path}"
        assert_equal "campus_access_denied", json_body["code"]
      end

      # 7) Expired student: write/trigger/edit/retry blocked with 422 student_not_in_care and ZERO AI calls;
      #    historical staff read remains allowed.
      expired_student = fixture[:stu_expired]
      expired_mistake = MistakeRecord.create!(
        campus: fixture[:campus_a],
        student: expired_student,
        recorded_date: today - 15.days,
        grade: 3,
        subject: "数学",
        question_summary: "45 + 38 进位漏加",
        knowledge_tags: [ "3年级数学", "两位数进位加法" ],
        cause_diagnosis: "计算粗心：个位满十未向十位进 1",
        status: MistakeRecord::STATUS_PENDING,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor_a],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor_a],
        updated_by_user: fixture[:tutor_a]
      )
      existing_expired_card = MistakeGuideCard.create!(
        campus: fixture[:campus_a],
        student: expired_student,
        mistake_record: expired_mistake,
        status: MistakeGuideCard::STATUS_AI_FALLBACK,
        prompt_version: "v1",
        trigger_source: MistakeGuideCard::TRIGGER_MANUAL,
        fallback_reason: "ai_timeout",
        step1_focus: "历史降级步骤一",
        step2_hint: "历史降级步骤二",
        step3_mini_check: "历史降级步骤三",
        folded_answer: "历史参考答案",
        answer_default_folded: true
      )

      AiGateway.adapter.calls.clear
      post "/api/v1/staff/students/#{expired_student.id}/mistakes/#{expired_mistake.id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      patch "/api/v1/staff/students/#{expired_student.id}/mistakes/#{expired_mistake.id}/guide_card",
        params: { step1_focus: "尝试改写已到期学员讲题卡" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      post "/api/v1/staff/students/#{expired_student.id}/mistakes/#{expired_mistake.id}/guide_card/retry",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]
      assert_empty AiGateway.adapter.calls, "Expired student MUST produce ZERO outbound AI calls"

      # Staff historical GET still works for expired student
      get "/api/v1/staff/students/#{expired_student.id}/mistakes/#{expired_mistake.id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal existing_expired_card.id, json_body.dig("guide_card", "id")
    end
  end

  test "on-demand whitelist auto-triggers ONLY for Top 3 weak knowledge points and PracticeSheet selections without blocking" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 18, min: 30) do
      fixture = setup_guide_card_fixture(today: today)
      student = fixture[:stu_a1]

      # Seed 3 distinct weak knowledge points K1 (3 mistakes), K2 (3 mistakes), K3 (3 mistakes)
      # directly so Top 3 weak points are deterministically K1, K2, K3 (each mastery_score = 15.0, count = 3).
      [
        [ "数学", "两位数乘两位数", 3 ],
        [ "数学", "长方形周长变式", 3 ],
        [ "语文", "形近字辨析", 3 ]
      ].each do |subj, tag, count|
        count.times do |idx|
          MistakeRecord.create!(
            campus: fixture[:campus_a],
            student: student,
            recorded_date: today - idx.days,
            grade: 3,
            subject: subj,
            question_summary: "#{tag} 历史错题 #{idx + 1}",
            knowledge_tags: [ "3年级#{subj}", tag ],
            cause_diagnosis: "历史错因 #{idx + 1}",
            status: MistakeRecord::STATUS_PENDING,
            status_updated_at: Time.current,
            status_updated_by_user: fixture[:tutor_a],
            source: MistakeRecord::SOURCE_MANUAL,
            created_by_user: fixture[:tutor_a],
            updated_by_user: fixture[:tutor_a]
          )
        end
      end
      Memory::LearningMemoryService.sync_snapshots_for_mistakes!(
        student: student,
        mistake_records: student.mistake_records.to_a,
        now: Time.current
      )

      # 1) Create a 1st mistake on K4 ("面积单位换算") -> count=1, NOT in Top 3 -> ZERO AI call
      AiGateway.adapter.calls.clear
      m_k4_first = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "面积单位换算" ],
        question_summary: "3 平方米等于多少平方分米？误写成 30。",
        cause_diagnosis: "概念混淆：把长度进率 10 当成面积进率 100",
        recorded_date: today
      )
      assert_empty socratic_ai_calls, "1st mistake on K4 must NOT trigger guide card"
      assert_nil MistakeGuideCard.find_by(mistake_record_id: m_k4_first)

      # 2) Create a 2nd mistake on K4 -> count=2, STILL ranked #4 behind K1(3), K2(3), K3(3) -> ZERO AI call!
      m_k4_second = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "面积单位换算" ],
        question_summary: "5 平方分米等于多少平方厘米？误写成 50。",
        cause_diagnosis: "概念混淆：面积单位进率记成 10",
        recorded_date: today
      )
      assert_empty socratic_ai_calls, "4th weakest knowledge point outside Top 3 must NOT auto-trigger guide card"
      assert_nil MistakeGuideCard.find_by(mistake_record_id: m_k4_second)

      # 3) Create a new mistake hitting K1 ("两位数乘两位数", in Top 3 weak points!) -> AUTO-TRIGGERS top_weak_knowledge!
      m_k1_new = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数乘两位数" ],
        question_summary: "46 × 28 竖式十位漏加进位 4，错算为 1248。",
        cause_diagnosis: "计算粗心：进位小数字未标出导致十位漏加",
        recorded_date: today
      )
      assert_equal 1, socratic_ai_calls.size, "Mistake hitting Top 3 weak point MUST auto-trigger guide card"

      get "/api/v1/staff/students/#{student.id}/mistakes/#{m_k1_new}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal "draft", json_body.dig("guide_card", "status")
      assert_equal "top_weak_knowledge", json_body.dig("guide_card", "trigger_source")
      assert_equal true, json_body.dig("guide_card", "answer_default_folded")

      # 4) Selecting ordinary un-carded mistake m_k4_first AND already-ready m_k1_new into a PracticeSheet:
      #    auto-triggers guide card ONLY for m_k4_first (practice_sheet) without re-calling AI for m_k1_new!
      AiGateway.adapter.calls.clear
      post "/api/v1/staff/students/#{student.id}/practice_sheets",
        params: {
          mistake_ids: [ m_k4_first, m_k1_new ],
          question_count: 5,
          practice_date: today.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      assert_equal "ready", json_body.dig("practice_sheet", "status")
      assert_equal 1, socratic_ai_calls.size,
        "PracticeSheet should generate guide card ONLY for un-carded m_k4_first, skipping already-ready m_k1_new"

      get "/api/v1/staff/students/#{student.id}/mistakes/#{m_k4_first}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal "draft", json_body.dig("guide_card", "status")
      assert_equal "practice_sheet", json_body.dig("guide_card", "trigger_source")

      # m_k1_new retains its original top_weak_knowledge card untouched
      get "/api/v1/staff/students/#{student.id}/mistakes/#{m_k1_new}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal "top_weak_knowledge", json_body.dig("guide_card", "trigger_source")
    end
  end

  test "same-brand content-hash cache reuses unedited non-personalized cards across campuses with zero duplicate AI call and scrubs full_name and nickname to neutral label in prompts and AI outputs" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 18, min: 45) do
      fixture = setup_guide_card_fixture(today: today)

      same_name_student = Student.create!(
        campus: fixture[:campus_a],
        school_class: fixture[:class_a],
        care_group: fixture[:group_a],
        full_name: "林小溪",
        nickname: "林小溪",
        grade: 3,
        care_expires_on: today + 60.days
      )
      same_name_mom = User.create!(
        phone_number: "13966668888",
        display_name: "林小溪妈妈",
        wechat_openid: "openid_same_mom_gc"
      )
      same_name_mom.user_roles.create!(role: User::PARENT, active: true)
      ParentStudentBinding.create!(
        student: same_name_student,
        user: same_name_mom,
        relation_label: "妈妈",
        is_primary: true
      )

      m_campus_a = create_mistake!(
        student: same_name_student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数乘两位数", "林小溪竖式进位" ],
        question_summary: "林小溪在第一实验小学3年级2班做 38 × 26 漏加进位，家长13966668888反馈",
        cause_diagnosis: "计算粗心：林小溪在阳光实验总校做竖式未标进位",
        recorded_date: today
      )

      # 1) First generation (no personal profile) invokes AiGateway ONCE with ZERO outbound PII,
      #    neutral student label "该学员", and marks card cache_eligible: true
      AiGateway.adapter.calls.clear
      post "/api/v1/staff/students/#{same_name_student.id}/mistakes/#{m_campus_a}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      card_a = json_body["guide_card"]
      assert_equal "draft", card_a["status"]
      assert_equal false, card_a["cache_hit"]
      assert_equal true, card_a["cache_eligible"]
      assert_equal false, card_a["manually_edited"]
      assert_equal 1, socratic_ai_calls.size

      outbound_call = socratic_ai_calls.first
      serialized_payload = JSON.generate(outbound_call[:payload])
      forbidden_pii = [
        "林小溪",
        fixture[:class_a].school_name,
        fixture[:class_a].full_name,
        "3年级2班",
        "三年级2班",
        same_name_mom.phone_number,
        fixture[:campus_a].name
      ]
      forbidden_pii.each do |secret|
        refute_includes serialized_payload, secret, "Outbound socratic_guide_card leaked PII: #{secret}"
      end
      refute_match(/(?<!\d)1[3-9]\d{9}(?!\d)/, serialized_payload, "Outbound socratic_guide_card leaked raw 11-digit mobile")
      assert_equal "该学员", outbound_call.dig(:payload, :context, :student_nickname)

      # 2) Student B in Campus B (distinct nickname "涵涵", same brand!) logs the SAME mistake with Campus B PII
      m_campus_b = create_mistake!(
        student: fixture[:stu_b1],
        token: fixture[:tutor_b_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数乘两位数", "周子涵竖式进位" ],
        question_summary: "涵涵在星河实验小学3年级5班做 38 × 26 漏加进位，家长13899990000反馈",
        cause_diagnosis: "计算粗心：周子涵在星河分校做竖式未标进位",
        recorded_date: today
      )

      # Triggering Student B's card hits same-brand content_hash cache -> ZERO additional FakeAiAdapter call!
      post "/api/v1/staff/students/#{fixture[:stu_b1].id}/mistakes/#{m_campus_b}/guide_card",
        headers: auth_headers(fixture[:tutor_b_token]),
        as: :json
      assert_response :created
      card_b = json_body["guide_card"]
      assert_equal "draft", card_b["status"]
      assert_equal true, card_b["cache_hit"]
      assert_equal true, card_b["cache_eligible"]
      assert_nil card_b["fallback_reason"]
      assert_equal card_a["content_hash"], card_b["content_hash"]
      assert_equal card_a["step1_focus"], card_b["step1_focus"]
      assert_equal card_a["step2_hint"], card_b["step2_hint"]
      assert_equal card_a["step3_mini_check"], card_b["step3_mini_check"]
      assert_equal card_a["folded_answer"], card_b["folded_answer"]
      assert_equal 1, socratic_ai_calls.size, "Same-brand cache hit MUST NOT invoke AiGateway a second time"

      # 3) Distinct full_name ("陈明轩") AND nickname ("轩轩") are BOTH scrubbed to "该学员"
      #    in outbound prompt/context AND in AI response text if echoed back by the model!
      AiGateway.adapter.calls.clear
      AiGateway.adapter.stub_response(
        :socratic_guide_card,
        {
          content: "{}",
          data: {
            step1_focus: "请先让陈明轩和轩轩用铅笔圈出原题里的关键数字。",
            step2_hint: "引导轩轩先对齐数位再标出进位小数字。",
            step3_mini_check: "请陈明轩独立完成 24 × 13 的小检验。",
            folded_answer: "参考答案：轩轩核对原题与小检验得数即可。"
          }
        }
      )
      m_echo = create_mistake!(
        student: fixture[:stu_a1],
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "竖式进位核对" ],
        question_summary: "陈明轩（轩轩）计算 29 × 17 时进位漏加",
        cause_diagnosis: "轩轩习惯漏标进位小数字",
        recorded_date: today
      )
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{m_echo}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created

      echo_call = socratic_ai_calls.first
      echo_outbound = JSON.generate(echo_call[:payload])
      refute_includes echo_outbound, "陈明轩"
      refute_includes echo_outbound, "轩轩"
      assert_equal "该学员", echo_call.dig(:payload, :context, :student_nickname)

      echo_card = json_body["guide_card"]
      [ echo_card["step1_focus"], echo_card["step2_hint"], echo_card["step3_mini_check"], echo_card["folded_answer"] ].each do |field_text|
        refute_includes field_text, "陈明轩", "AI output MUST scrub legal full_name"
        refute_includes field_text, "轩轩", "AI output MUST scrub student nickname"
        assert_includes field_text, "该学员"
      end
    end
  end

  test "student with personalized StudentTutoringProfile gets prioritized prompt injection with cache_eligible false so Student B never inherits personalized coaching via brand cache" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 18, min: 50) do
      fixture = setup_guide_card_fixture(today: today)
      stu_a = fixture[:stu_a1]
      stu_b = fixture[:stu_b1]

      # Populate BOTH Manual Notes Zone and AI Auto Zone on Student A's TutoringProfile with PII + nickname
      profile = Memory::LearningMemoryService.find_or_create_profile!(student: stu_a)
      patch "/api/v1/staff/students/#{stu_a.id}/tutoring_profile/manual_notes",
        params: {
          manual_notes: "陈明轩（轩轩）来自第一实验小学3年级2班，在阳光实验总校写竖式需要先夸字迹再引导验算，妈妈电话13912345678。",
          expected_lock_version: 0
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      profile.reload.write_ai_zone!(
        ai_summary: {
          "headline" => "轩轩近期竖式乘法进位易遗漏",
          "learning_rhythm" => "前半段专注度较高，后半段易跳步",
          "care_tips" => "提示标出进位小数字",
          "observations" => [
            {
              "key" => "obs_1",
              "category" => "knowledge_weakness",
              "title" => "竖式进位巩固",
              "detail" => "需要强化两位数乘两位数进位标记"
            }
          ]
        },
        ai_evidence_refs: [],
        refreshed_at: Time.current
      )

      m_a = create_mistake!(
        student: stu_a,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数乘两位数" ],
        question_summary: "计算 38 × 26 竖式十位漏加进位 4",
        cause_diagnosis: "计算粗心：进位小数字未标出",
        recorded_date: today
      )

      AiGateway.adapter.calls.clear
      AiGateway.adapter.stub_response(
        :socratic_guide_card,
        {
          content: "{}",
          data: {
            step1_focus: "【个性化定制引导】先肯定字迹工整，再圈出 38 × 26 的个位与十位数字。",
            step2_hint: "【个性化定制思路】先标出进位小数字再相加。",
            step3_mini_check: "【个性化定制检验】独立练习 27 × 14。",
            folded_answer: "【个性化参考答案】38 × 26 = 988；27 × 14 = 378。"
          }
        }
      )

      post "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_a}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      card_a = json_body["guide_card"]
      assert_equal "draft", card_a["status"]
      assert_equal false, card_a["cache_hit"]
      assert_equal false, card_a["cache_eligible"],
        "Personalized card generated with StudentTutoringProfile MUST have cache_eligible: false"
      assert_equal 1, socratic_ai_calls.size

      # Verify Manual Notes prioritized over AI Auto Zone AND zero PII (including nickname!)
      outbound_call = socratic_ai_calls.first
      serialized_payload = JSON.generate(outbound_call[:payload])
      [ "陈明轩", "轩轩", fixture[:class_a].school_name, "3年级2班", fixture[:mom].phone_number, fixture[:campus_a].name ].each do |secret|
        refute_includes serialized_payload, secret, "Personalized outbound prompt leaked PII: #{secret}"
      end
      assert_equal "该学员", outbound_call.dig(:payload, :context, :student_nickname)

      prompt_text = outbound_call.dig(:payload, :prompt).to_s
      manual_idx = prompt_text.index("老师人工固定备注区")
      ai_idx = prompt_text.index("AI 自动综合区")
      assert_not_nil manual_idx, "Personalized prompt must include Manual Notes Zone"
      assert_not_nil ai_idx, "Personalized prompt must include AI Auto Zone"
      assert manual_idx < ai_idx, "Manual Notes Zone MUST appear strictly before AI Auto Zone"

      # Student B in Campus B (no personalized profile) logs the EXACT SAME scrubbed mistake
      AiGateway.adapter.reset_simulations!
      m_b = create_mistake!(
        student: stu_b,
        token: fixture[:tutor_b_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数乘两位数" ],
        question_summary: "计算 38 × 26 竖式十位漏加进位 4",
        cause_diagnosis: "计算粗心：进位小数字未标出",
        recorded_date: today
      )

      post "/api/v1/staff/students/#{stu_b.id}/mistakes/#{m_b}/guide_card",
        headers: auth_headers(fixture[:tutor_b_token]),
        as: :json
      assert_response :created
      card_b = json_body["guide_card"]
      assert_equal card_a["content_hash"], card_b["content_hash"]
      assert_equal false, card_b["cache_hit"], "Student B MUST NOT inherit Student A's personalized card via brand cache"
      assert_equal true, card_b["cache_eligible"]
      assert_equal 2, socratic_ai_calls.size
      refute_includes card_b["step1_focus"], "个性化定制引导"
    end
  end

  test "15s timeout, malformed JSON, and moderation failure gracefully persist subject+habit ai_fallback templates without blocking PracticeSheet, never poison cache, and recover on retry" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 0) do
      fixture = setup_guide_card_fixture(today: today)
      student = fixture[:stu_a1]

      # 1) 15s hard timeout on :socratic_guide_card while creating a PracticeSheet ->
      #    PracticeSheet succeeds cleanly (201 ready, zero 500/blocking), while guide card falls back to Chinese 书写错别字 template
      m_cn = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "语文",
        knowledge_tags: [ "3年级语文", "古诗易错字" ],
        question_summary: "古诗默写“孤帆远影碧空尽”中“孤”错写成“狐”。",
        cause_diagnosis: "书写错别字：偏旁笔画混淆写错",
        recorded_date: today
      )

      AiGateway.adapter.calls.clear
      AiGateway.adapter.simulate_timeout!(:socratic_guide_card)

      post "/api/v1/staff/students/#{student.id}/practice_sheets",
        params: { mistake_ids: [ m_cn ], question_count: 5, practice_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      assert_equal "ready", json_body.dig("practice_sheet", "status")

      get "/api/v1/staff/students/#{student.id}/mistakes/#{m_cn}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      cn_fallback = json_body["guide_card"]
      assert_equal "ai_fallback", cn_fallback["status"]
      assert_equal "降级模板", cn_fallback["status_label"]
      assert_equal "ai_timeout", cn_fallback["fallback_reason"]
      assert_equal false, cn_fallback["cache_hit"]
      assert_equal true, cn_fallback["can_retry"]
      assert_equal true, cn_fallback["can_edit"]
      assert_equal true, cn_fallback["answer_default_folded"]
      assert_includes cn_fallback["step1_focus"], "偏旁"
      assert_includes cn_fallback["step3_mini_check"], "听写"

      # ai_fallback card MUST remain strictly omitted from Parent endpoints
      get "/api/v1/parent/students/#{student.id}/mistakes/#{m_cn}",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      refute json_body["mistake"].key?("guide_card"), "ai_fallback guide_card MUST NOT be visible to parents"

      # Another student with the EXACT SAME Chinese mistake MUST NOT hit cache from the ai_fallback row!
      AiGateway.adapter.reset_simulations!
      AiGateway.adapter.calls.clear
      m_cn_b = create_mistake!(
        student: fixture[:stu_b1],
        token: fixture[:tutor_b_token],
        subject: "语文",
        knowledge_tags: [ "3年级语文", "古诗易错字" ],
        question_summary: "古诗默写“孤帆远影碧空尽”中“孤”错写成“狐”。",
        cause_diagnosis: "书写错别字：偏旁笔画混淆写错",
        recorded_date: today
      )
      post "/api/v1/staff/students/#{fixture[:stu_b1].id}/mistakes/#{m_cn_b}/guide_card",
        headers: auth_headers(fixture[:tutor_b_token]),
        as: :json
      assert_response :created
      assert_equal "draft", json_body.dig("guide_card", "status")
      assert_equal false, json_body.dig("guide_card", "cache_hit"), "Fallback cards MUST NEVER be reused as cache hits"
      assert_equal 1, socratic_ai_calls.size

      # 2) Malformed/incomplete JSON output -> graceful ai_fallback with invalid_response matching English 概念混淆 template
      m_en = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "英语",
        knowledge_tags: [ "3年级英语", "一般现在时三单" ],
        question_summary: "Tom usually walk to school 忘记动词加 s。",
        cause_diagnosis: "概念混淆：第三人称单数语法规则未区分",
        recorded_date: today
      )
      AiGateway.adapter.stub_response(
        :socratic_guide_card,
        { content: "{}", data: { step1_focus: "只有第一步，缺其余字段" } }
      )
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m_en}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      en_fallback = json_body["guide_card"]
      assert_equal "ai_fallback", en_fallback["status"]
      assert_equal "invalid_response", en_fallback["fallback_reason"]
      assert_equal false, en_fallback["cache_hit"]
      assert_includes en_fallback["step2_hint"], "语法规则"

      # 3) Unsafe AI output failing ContentModerationGuard -> graceful ai_fallback with content_safety
      m_math = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "应用题审题" ],
        question_summary: "靠墙围长方形菜地漏看一面靠墙条件。",
        cause_diagnosis: "审题漏条件：忽略一面靠墙关键词",
        recorded_date: today
      )
      AiGateway.adapter.stub_response(
        :socratic_guide_card,
        {
          content: "{}",
          data: {
            step1_focus: "违规代写保过广告内容",
            step2_hint: "提示思路",
            step3_mini_check: "同类小检验",
            folded_answer: "参考答案"
          }
        }
      )
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m_math}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      assert_equal "ai_fallback", json_body.dig("guide_card", "status")
      assert_equal "content_safety", json_body.dig("guide_card", "fallback_reason")
      assert_includes json_body.dig("guide_card", "step1_focus"), "限定词"

      # 4) Staff edits fallback template text on m_cn -> transitions cleanly to `draft`
      #    (manually_edited: true, cache_eligible: false, fallback_reason: nil, can_retry: false),
      #    so retrying the promoted draft is rejected with 422 while unedited ai_fallback m_en retries cleanly!
      AiGateway.adapter.reset_simulations!
      edited_cn_step1 = "老师手工补充：请先圈出“孤”字右边的“瓜”并对比“狐”字偏旁。"
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m_cn}/guide_card",
        params: {
          step1_focus: edited_cn_step1
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "draft", json_body.dig("guide_card", "status")
      assert_equal "已就绪", json_body.dig("guide_card", "status_label")
      assert_nil json_body.dig("guide_card", "fallback_reason")
      assert_equal true, json_body.dig("guide_card", "manually_edited")
      assert_equal false, json_body.dig("guide_card", "cache_eligible")
      assert_equal false, json_body.dig("guide_card", "can_retry")
      assert_equal edited_cn_step1, json_body.dig("guide_card", "step1_focus")

      # Retrying the promoted draft card returns 422 (only ai_fallback is retryable)
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m_cn}/guide_card/retry",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "guide_card_not_retryable", json_body["code"]

      # Retrying unedited ai_fallback card m_en once AI recovers -> transitions to ready draft
      AiGateway.adapter.calls.clear
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m_en}/guide_card/retry",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      retried = json_body["guide_card"]
      assert_equal "draft", retried["status"]
      assert_equal "已就绪", retried["status_label"]
      assert_nil retried["fallback_reason"]
      assert_equal false, retried["cache_hit"]
      assert_equal true, retried["cache_eligible"]
      assert_equal false, retried["manually_edited"]
      assert_equal false, retried["can_retry"]
      assert_equal 1, socratic_ai_calls.size

      # Still hidden from parent until explicit human publish gate
      get "/api/v1/parent/students/#{student.id}/mistakes/#{m_en}",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      refute json_body["mistake"].key?("guide_card")
    end
  end

  test "DailyReport photo upload with contains_mistake auto-triggers Top 3 weak guide card and 15s socratic timeout never blocks DailyReport draft or confirm_send" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 15) do
      fixture = setup_guide_card_fixture(today: today)
      student = fixture[:stu_a1]

      # Seed 2 prior mistakes on "两位数乘两位数" so it is deterministically in Top 3 weak points,
      # while the other 2 extracted topics ("长方形周长变式", "古诗易错字") will have count=1 (not Top 3).
      2.times do |idx|
        MistakeRecord.create!(
          campus: fixture[:campus_a],
          student: student,
          recorded_date: today - (idx + 1).days,
          grade: 3,
          subject: "数学",
          question_summary: "历史两位数乘法竖式错题 #{idx + 1}",
          knowledge_tags: [ "3年级数学", "两位数乘两位数" ],
          cause_diagnosis: "计算习惯：进位漏加",
          status: MistakeRecord::STATUS_PENDING,
          status_updated_at: Time.current,
          status_updated_by_user: fixture[:tutor_a],
          source: MistakeRecord::SOURCE_MANUAL,
          created_by_user: fixture[:tutor_a],
          updated_by_user: fixture[:tutor_a]
        )
      end
      Memory::LearningMemoryService.sync_snapshots_for_mistakes!(
        student: student,
        mistake_records: student.mistake_records.to_a,
        now: Time.current
      )

      # Simulate 15s hard timeout ONLY on :socratic_guide_card while vision extraction and DailyReport AI remain healthy
      AiGateway.adapter.calls.clear
      AiGateway.adapter.simulate_timeout!(:socratic_guide_card)

      photo = Rack::Test::UploadedFile.new(
        StringIO.new(WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES),
        "image/png",
        true,
        original_filename: "daily_top_weak_socratic_case.png"
      )
      post "/api/v1/staff/students/#{student.id}/daily_report/photos",
        params: {
          report_date: today.iso8601,
          file: photo,
          contains_mistake: true
        },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :created
      assert_equal "succeeded", json_body.dig("daily_report", "photos", 0, "mistake_extraction", "status")
      assert_equal 3, json_body.dig("daily_report", "photos", 0, "mistake_extraction", "extracted_count")

      # Verify ONLY the Top-3-weak extracted mistake ("两位数乘两位数") attempted guide card generation
      # and landed cleanly in `ai_fallback` (zero 500, zero blocking!)
      assert_equal 1, socratic_ai_calls.size
      extracted_records = MistakeRecord.where(student: student, source: MistakeRecord::SOURCE_AI_VISION).order(:id).to_a
      assert_equal 3, extracted_records.size

      top_weak_rec = extracted_records.find { |r| Array(r.knowledge_tags).include?("两位数乘两位数") }
      non_top_recs = extracted_records - [ top_weak_rec ]
      assert_not_nil top_weak_rec

      get "/api/v1/staff/students/#{student.id}/mistakes/#{top_weak_rec.id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      fallback_card = json_body["guide_card"]
      assert_not_nil fallback_card
      assert_equal "ai_fallback", fallback_card["status"]
      assert_equal "ai_timeout", fallback_card["fallback_reason"]
      assert_equal "top_weak_knowledge", fallback_card["trigger_source"]
      assert_equal false, fallback_card["cache_eligible"]
      assert fallback_card["step1_focus"].present?

      non_top_recs.each do |rec|
        assert_nil MistakeGuideCard.find_by(mistake_record_id: rec.id),
          "Non-Top-3 extracted mistake (#{rec.knowledge_tags.inspect}) must NOT auto-trigger guide card"
      end

      # DailyReport AI draft generation AND human confirm_send both proceed cleanly with ZERO blocking
      post "/api/v1/staff/students/#{student.id}/daily_report/generate",
        params: { report_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "ready_for_review", json_body.dig("daily_report", "status")

      post "/api/v1/staff/students/#{student.id}/daily_report/confirm_send",
        params: { report_date: today.iso8601, guide_card_mistake_ids: [] },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "sent", json_body.dig("daily_report", "status")

      # Parent now sees sent DailyReport mistakes, but the ai_fallback guide card remains strictly hidden
      get "/api/v1/parent/students/#{student.id}/mistakes/#{top_weak_rec.id}",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      refute json_body["mistake"].key?("guide_card"), "Unpublished ai_fallback guide card must remain hidden from parents"
    end
  end

  test "tutor edit on ai_fallback card promotes to manually_edited draft protected from PracticeSheet overwrite and excluded from brand cache for Student B" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 20) do
      fixture = setup_guide_card_fixture(today: today)
      stu_a = fixture[:stu_a1]
      stu_b = fixture[:stu_b1]

      # 1) Create mistake for Student A and force initial card into ai_fallback via 15s timeout
      m_a = create_mistake!(
        student: stu_a,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数减法退位" ],
        question_summary: "72 - 38 竖式借位后十位忘记减 1，算成 44。",
        cause_diagnosis: "计算粗心：退位点未标注导致十位少减 1",
        recorded_date: today
      )
      AiGateway.adapter.simulate_timeout!(:socratic_guide_card)
      post "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_a}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      assert_equal "ai_fallback", json_body.dig("guide_card", "status")

      # 2) Tutor A manually edits the ai_fallback card -> promotes to `draft` with manually_edited: true, cache_eligible: false
      AiGateway.adapter.reset_simulations!
      tutor_step1 = "【李老师人工精修第一步】请学员先在十位 7 的头顶画一个小退位点，圈出个位 2 减 8 不够减。"
      tutor_step2 = "【李老师人工精修第二步】先算 12 - 8，再提醒自己十位借走 1 后剩下 6 减 3。"
      tutor_step3 = "【李老师人工精修第三步】同类小检验：列竖式算 63 - 27 并标出退位点。"
      tutor_answer = "【李老师人工精修参考答案】原题 72 - 38 = 34；小检验 63 - 27 = 36。"

      patch "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_a}/guide_card",
        params: {
          step1_focus: tutor_step1,
          step2_hint: tutor_step2,
          step3_mini_check: tutor_step3,
          folded_answer: tutor_answer
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      edited = json_body["guide_card"]
      assert_equal "draft", edited["status"]
      assert_nil edited["fallback_reason"]
      assert_equal true, edited["manually_edited"]
      assert_equal false, edited["cache_eligible"]
      assert_equal false, edited["can_retry"]

      # 3) Selecting m_a into a PracticeSheet MUST NOT re-trigger AI or overwrite Tutor A's manual edits!
      AiGateway.adapter.calls.clear
      post "/api/v1/staff/students/#{stu_a.id}/practice_sheets",
        params: { mistake_ids: [ m_a ], question_count: 5, practice_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      assert_equal "ready", json_body.dig("practice_sheet", "status")
      assert_empty socratic_ai_calls, "PracticeSheet MUST NOT re-enqueue a tutor-edited card"

      get "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_a}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal "draft", json_body.dig("guide_card", "status")
      assert_equal tutor_step1, json_body.dig("guide_card", "step1_focus")
      assert_equal tutor_step2, json_body.dig("guide_card", "step2_hint")
      assert_equal tutor_step3, json_body.dig("guide_card", "step3_mini_check")
      assert_equal tutor_answer, json_body.dig("guide_card", "folded_answer")

      # 4) Student B in Campus B logs the EXACT SAME scrubbed mistake -> MUST NOT receive Tutor A's edited text via cache!
      m_b = create_mistake!(
        student: stu_b,
        token: fixture[:tutor_b_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数减法退位" ],
        question_summary: "72 - 38 竖式借位后十位忘记减 1，算成 44。",
        cause_diagnosis: "计算粗心：退位点未标注导致十位少减 1",
        recorded_date: today
      )
      AiGateway.adapter.calls.clear
      post "/api/v1/staff/students/#{stu_b.id}/mistakes/#{m_b}/guide_card",
        headers: auth_headers(fixture[:tutor_b_token]),
        as: :json
      assert_response :created
      card_b = json_body["guide_card"]
      assert_equal edited["content_hash"], card_b["content_hash"]
      assert_equal false, card_b["cache_hit"], "Tutor-edited Card A MUST NEVER be reused as brand cache for Student B"
      assert_equal true, card_b["cache_eligible"]
      assert_equal 1, socratic_ai_calls.size
      refute_includes card_b["step1_focus"], "李老师人工精修"

      # 5) Defensive invariant: even if a manually_edited card hits on_failure during background execution,
      #    its 3-step tutor-edited text is NEVER overwritten by the fallback template!
      card_a_record = MistakeGuideCard.find(edited["id"])
      card_a_record.update!(status: MistakeGuideCard::STATUS_QUEUED)
      AiGateway.adapter.simulate_timeout!(:socratic_guide_card)
      Mistakes::SocraticGuideService.execute!(guide_card_id: card_a_record.id, bypass_cache: true)
      card_a_record.reload
      assert_equal MistakeGuideCard::STATUS_AI_FALLBACK, card_a_record.status
      assert_equal tutor_step1, card_a_record.step1_focus
      assert_equal tutor_step2, card_a_record.step2_hint
      assert_equal tutor_step3, card_a_record.step3_mini_check
      assert_equal tutor_answer, card_a_record.folded_answer
    end
  end

  test "editing MistakeRecord content updates unpublished guide card content_hash without clobbering manual text and triggers Top 3 weak auto-generation when updated tags enter Top 3" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 25) do
      fixture = setup_guide_card_fixture(today: today)
      stu_a = fixture[:stu_a1]

      # 1) Create mistake + generate unedited cacheable guide card -> editing MistakeRecord summary
      #    updates content_hash and flips cache_eligible true -> false (preventing stale cache hits!)
      m_unedited = create_mistake!(
        student: stu_a,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "笔算除法试商" ],
        question_summary: "84 ÷ 4 竖式忘记写个位商 1。",
        cause_diagnosis: "计算习惯：数位未对齐",
        recorded_date: today
      )
      post "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_unedited}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      unedited_old_hash = json_body.dig("guide_card", "content_hash")
      assert_equal true, json_body.dig("guide_card", "cache_eligible")

      patch "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_unedited}",
        params: { question_summary: "96 ÷ 3 竖式忘记写个位商 2。" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      refute_equal unedited_old_hash, json_body.dig("mistake", "guide_card", "content_hash")
      assert_equal false, json_body.dig("mistake", "guide_card", "cache_eligible"),
        "Editing mistake content must clear cache_eligible on stale unpublished card"

      # 1b) Create mistake + generate guide card + tutor-edit it -> editing MistakeRecord summary
      #     updates content_hash without clobbering manually_edited text!
      m_edit = create_mistake!(
        student: stu_a,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "估算与口算" ],
        question_summary: "估算 49 × 6 错估成 240。",
        cause_diagnosis: "计算习惯：未把 49 四舍五入为 50",
        recorded_date: today
      )
      post "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_edit}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      old_hash = json_body.dig("guide_card", "content_hash")
      assert_equal true, json_body.dig("guide_card", "cache_eligible")

      manual_step1 = "【保留手工文本】先圈出接近整十的数字 49。"
      patch "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_edit}/guide_card",
        params: { step1_focus: manual_step1 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      # Update MistakeRecord question_summary -> content_hash updates, cache_eligible stays false, manual text preserved!
      patch "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_edit}",
        params: { question_summary: "估算 59 × 6 错估成 300（正确约 360）。" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      updated_card = json_body.dig("mistake", "guide_card")
      assert_not_nil updated_card
      refute_equal old_hash, updated_card["content_hash"]
      assert_equal false, updated_card["cache_eligible"]
      assert_equal manual_step1, updated_card["step1_focus"], "Mistake content edit MUST NOT clobber manually_edited guide card text"

      # 2) Seed 2 mistakes on "小数加减对齐" so it becomes a Top 3 weak point, create an un-carded mistake
      #    with a different tag (no card), then PATCH its knowledge_tags onto "小数加减对齐" -> auto-enqueues!
      2.times do |idx|
        MistakeRecord.create!(
          campus: fixture[:campus_a],
          student: stu_a,
          recorded_date: today - (idx + 1).days,
          grade: 3,
          subject: "数学",
          question_summary: "小数加减历史错题 #{idx + 1}",
          knowledge_tags: [ "3年级数学", "小数加减对齐" ],
          cause_diagnosis: "小数点未对齐",
          status: MistakeRecord::STATUS_PENDING,
          status_updated_at: Time.current,
          status_updated_by_user: fixture[:tutor_a],
          source: MistakeRecord::SOURCE_MANUAL,
          created_by_user: fixture[:tutor_a],
          updated_by_user: fixture[:tutor_a]
        )
      end
      Memory::LearningMemoryService.sync_snapshots_for_mistakes!(
        student: stu_a,
        mistake_records: stu_a.mistake_records.to_a,
        now: Time.current
      )

      AiGateway.adapter.calls.clear
      m_retag = create_mistake!(
        student: stu_a,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "时间换算" ],
        question_summary: "3.5 + 1.25 错算成 1.60（小数点未对齐）。",
        cause_diagnosis: "数位对齐习惯薄弱",
        recorded_date: today
      )
      assert_empty socratic_ai_calls
      assert_nil MistakeGuideCard.find_by(mistake_record_id: m_retag)

      patch "/api/v1/staff/students/#{stu_a.id}/mistakes/#{m_retag}",
        params: { knowledge_tags: [ "3年级数学", "小数加减对齐" ] },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal 1, socratic_ai_calls.size
      retagged_card = json_body.dig("mistake", "guide_card")
      assert_not_nil retagged_card
      assert_equal "draft", retagged_card["status"]
      assert_equal "top_weak_knowledge", retagged_card["trigger_source"]
    end
  end

  test "published guide card becomes parent-visible with folded answer default, stays read-only after expiry, and locks staff edit/retry" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 30) do
      fixture = setup_guide_card_fixture(today: today)
      student = fixture[:stu_a1]

      m_id = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "周长计算" ],
        question_summary: "正方形边长 9 厘米求周长误算成 18 厘米。",
        cause_diagnosis: "概念混淆：把四条边相加错算成两条边",
        recorded_date: today
      )

      post "/api/v1/staff/students/#{student.id}/mistakes/#{m_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      card_id = json_body.dig("guide_card", "id")

      # Simulate explicit human-in-the-loop release (Ticket 05 bundled publish gate)
      MistakeGuideCard.find(card_id).update!(
        status: MistakeGuideCard::STATUS_PUBLISHED,
        approved_by_user: fixture[:tutor_a],
        approved_at: Time.current,
        published_via: MistakeGuideCard::PUBLISHED_VIA_DAILY_REPORT
      )

      # Parent now receives published guide_card with answer_default_folded: true and zero internal staff fields
      get "/api/v1/parent/students/#{student.id}/mistakes/#{m_id}",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      parent_card = json_body.dig("mistake", "guide_card")
      assert_not_nil parent_card
      assert_equal "published", parent_card["status"]
      assert_equal true, parent_card["answer_default_folded"]
      assert parent_card["step1_focus"].present?
      assert parent_card["step2_hint"].present?
      assert parent_card["step3_mini_check"].present?
      assert parent_card["folded_answer"].present?
      refute parent_card.key?("fallback_reason")
      refute parent_card.key?("cache_hit")
      refute parent_card.key?("trigger_source")
      refute parent_card.key?("content_hash")

      # Published card is locked against staff edit, retry, or re-generation
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m_id}/guide_card",
        params: { step1_focus: "试图篡改已放行讲题卡" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "guide_card_already_published", json_body["code"]

      post "/api/v1/staff/students/#{student.id}/mistakes/#{m_id}/guide_card/retry",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "guide_card_not_retryable", json_body["code"]

      post "/api/v1/staff/students/#{student.id}/mistakes/#{m_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "guide_card_already_published", json_body["code"]

      # Even after student expires, bound parent still reads historically published guide card read-only
      student.update!(care_expires_on: today - 1.day, lifecycle_status: Student::EXPIRED)
      get "/api/v1/parent/students/#{student.id}/mistakes/#{m_id}",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      assert_equal card_id, json_body.dig("mistake", "guide_card", "id")
      assert_equal true, json_body.dig("mistake", "guide_card", "answer_default_folded")
    end
  end

  private

  def socratic_ai_calls
    AiGateway.adapter.calls.select do |c|
      c[:method] == :compose_educational_content && c.dig(:payload, :task) == :socratic_guide_card
    end
  end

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

  def setup_guide_card_fixture(today: Date.current)
    campus_a = Campus.create!(name: "阳光实验总校", address: "学府路88号", contact_phone: "010-88881111")
    campus_b = Campus.create!(name: "星河分校", address: "科苑路66号", contact_phone: "010-88882222")

    class_a = SchoolClass.create!(campus: campus_a, school_name: "第一实验小学", grade: 3, class_number: 2)
    class_b = SchoolClass.create!(campus: campus_b, school_name: "星河实验小学", grade: 3, class_number: 5)

    group_a = CareGroup.create!(campus: campus_a, name: "阳光三年级晚托组")
    group_b = CareGroup.create!(campus: campus_b, name: "星河三年级晚托组")

    manager = User.create!(phone_number: "13800140001", display_name: "王店长", wechat_openid: "openid_mgr_gc")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    tutor_a = User.create!(phone_number: "13800140002", display_name: "李辅导老师", wechat_openid: "openid_tutor_a_gc")
    tutor_a.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(
      user: tutor_a,
      campus: campus_a,
      care_group: group_a,
      tutor_name: "李辅导老师",
      phone_number: tutor_a.phone_number,
      active: true
    )
    group_a.update!(lead_tutor_user: tutor_a)

    tutor_b = User.create!(phone_number: "13800140003", display_name: "赵辅导老师", wechat_openid: "openid_tutor_b_gc")
    tutor_b.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(
      user: tutor_b,
      campus: campus_b,
      care_group: group_b,
      tutor_name: "赵辅导老师",
      phone_number: tutor_b.phone_number,
      active: true
    )
    group_b.update!(lead_tutor_user: tutor_b)

    stu_a1 = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "陈明轩",
      nickname: "轩轩",
      grade: 3,
      care_expires_on: today + 60.days
    )
    stu_b1 = Student.create!(
      campus: campus_b,
      school_class: class_b,
      care_group: group_b,
      full_name: "周子涵",
      nickname: "涵涵",
      grade: 3,
      care_expires_on: today + 60.days
    )
    stu_expired = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "吴思源",
      nickname: "源源",
      grade: 3,
      care_expires_on: today - 2.days,
      lifecycle_status: Student::EXPIRED
    )

    mom = User.create!(phone_number: "13912345678", display_name: "轩轩妈妈", wechat_openid: "openid_mom_gc")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_a1, user: mom, relation_label: "妈妈", is_primary: true)
    ParentStudentBinding.create!(student: stu_expired, user: mom, relation_label: "妈妈", is_primary: true)

    guest = User.create!(phone_number: "13700140099", display_name: "访客家长", wechat_openid: "openid_guest_gc")

    {
      campus_a: campus_a,
      campus_b: campus_b,
      class_a: class_a,
      class_b: class_b,
      group_a: group_a,
      group_b: group_b,
      manager: manager,
      tutor_a: tutor_a,
      tutor_b: tutor_b,
      stu_a1: stu_a1,
      stu_b1: stu_b1,
      stu_expired: stu_expired,
      mom: mom,
      guest: guest,
      manager_token: login_as_phone(manager.phone_number),
      tutor_a_token: login_as_phone(tutor_a.phone_number),
      tutor_b_token: login_as_phone(tutor_b.phone_number),
      mom_token: login_as_phone(mom.phone_number),
      guest_token: login_as_phone(guest.phone_number)
    }
  end
end
