require "test_helper"

# Seam regression tests verifying Candidate 2:
# 1) Automatic outbound minor PII scrubbing at the AiGateway adapter seam (standard & neutral modes)
# 2) Pre-AI + commit-time TOCTOU in-care freeze enforcement inside Ai::AsyncTaskRunner
# 3) Stateless Memory::ProfileSynthesizer unification onto Ai::AsyncTaskRunner + StudentTutoringProfile freeze helpers
class UnifiedAiExecutionPrivacyAndFreezeSeamTest < ActiveSupport::TestCase
  class MidFlightSpyAdapter < AiGateway::FakeAdapter
    def initialize(on_compose: nil)
      super()
      @on_compose = on_compose
    end

    def compose_educational_content(task:, prompt:, system_prompt: nil, context: {}, response_format: :json)
      @on_compose&.call(task)
      super
    end
  end

  test "AiGateway automatically scrubs minor PII across prompt, system_prompt, and nested context in standard and neutral modes" do
    fixture = setup_ai_seam_fixture
    student = fixture[:student]

    # Standard student mode: strips legal full_name, day-school class, campus name, campus phone, parent mobile
    AiGateway.compose_educational_content(
      task: :daily_report,
      student: student,
      system_prompt: "请为#{student.full_name}（#{fixture[:school_class].full_name}）生成评价，校区：#{fixture[:campus].name}",
      prompt: "学员#{student.full_name}（小名#{student.nickname}）今天表现不错，家长电话#{fixture[:parent].phone_number}，校区座机#{fixture[:campus].contact_phone}",
      context: {
        student_nickname: student.nickname,
        nested: {
          school_label: fixture[:school_class].full_name,
          highlights: [ "学员#{student.full_name}在#{fixture[:campus].name}认真完成作业" ]
        },
        grade: student.grade
      }
    )

    std_call = AiGateway.adapter.calls.last
    [ std_call[:system_prompt], std_call[:prompt], std_call[:context].to_json ].each do |outbound|
      assert_not_includes outbound, student.full_name
      assert_not_includes outbound, fixture[:school_class].school_name
      assert_not_includes outbound, fixture[:campus].name
      assert_not_includes outbound, fixture[:campus].contact_phone
      assert_not_includes outbound, fixture[:parent].phone_number
    end
    assert_includes std_call[:prompt], student.nickname
    assert_equal student.nickname, std_call.dig(:context, :student_nickname)

    # Neutral student mode (used for brand-cache Socratic guide cards): ALSO strips nickname
    AiGateway.compose_educational_content(
      task: :socratic_guide_card,
      student: student,
      neutral_student: true,
      system_prompt: "针对#{student.nickname}的讲题卡",
      prompt: "#{student.full_name}（#{student.nickname}）在#{fixture[:school_class].school_name}练习分数计算",
      context: { student_nickname: student.nickname, note: "#{student.nickname}需要写清步骤" }
    )

    neutral_call = AiGateway.adapter.calls.last
    [ neutral_call[:system_prompt], neutral_call[:prompt], neutral_call[:context].to_json ].each do |outbound|
      assert_not_includes outbound, student.full_name
      assert_not_includes outbound, student.nickname
      assert_not_includes outbound, fixture[:school_class].school_name
      assert_includes outbound, Privacy::MinorTextScrubber::STUDENT_PLACEHOLDER
    end

    # Vision & ASR endpoints also enforce automatic outbound scrubbing
    AiGateway.analyze_study_images(
      task: :extract_mistakes,
      images: [ { bytes: "img", filename: "hw.jpg", content_type: "image/jpeg" } ],
      prompt: "识别#{student.full_name}在#{fixture[:school_class].school_name}的错题",
      context: { raw_note: "联系家长#{fixture[:parent].phone_number}" },
      student: student
    )
    vision_call = AiGateway.adapter.calls.last
    assert_not_includes vision_call[:prompt], student.full_name
    assert_not_includes vision_call.dig(:context, :raw_note), fixture[:parent].phone_number

    AiGateway.transcribe_voice(
      audio_bytes: "aud",
      filename: "v.mp3",
      content_type: "audio/mpeg",
      prompt: "转写#{student.full_name}的语音",
      context: { campus_note: fixture[:campus].name },
      student: student
    )
    voice_call = AiGateway.adapter.calls.last
    assert_not_includes voice_call[:prompt], student.full_name
    assert_not_includes voice_call.dig(:context, :campus_note), fixture[:campus].name
  ensure
    AiGateway.reset_adapter!
  end

  test "Ai::AsyncTaskRunner blocks commit-time TOCTOU when student expires or archives mid-flight across status and stateless pipelines" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 18, min: 30) do
      fixture = setup_ai_seam_fixture(today: today)
      student = fixture[:student]

      # Seed DailyReport + MistakeRecord + MistakeGuideCard + existing L3 profile
      report = DailyReport.create!(
        campus: fixture[:campus],
        student: student,
        care_group: fixture[:care_group],
        report_date: today,
        grade_band: DailyReport::GRADE_BAND_LOWER,
        status: DailyReport::STATUS_AI_GENERATING,
        operator_user: fixture[:tutor],
        ai_highlight: "占位亮点",
        ai_detail: "占位详情",
        ai_advice: "占位建议"
      )

      mistake = MistakeRecord.create!(
        campus: fixture[:campus],
        student: student,
        recorded_date: today,
        grade: 3,
        subject: "数学",
        question_summary: "36 × 12 进位漏加",
        knowledge_tags: [ "3年级数学", "两位数乘法" ],
        cause_diagnosis: "未标记十位进位",
        status: MistakeRecord::STATUS_PENDING,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor],
        updated_by_user: fixture[:tutor]
      )
      Memory::LearningMemoryService.sync_snapshots_for_mistakes!(student: student, mistake_records: [ mistake ])

      card = MistakeGuideCard.create!(
        campus: fixture[:campus],
        student: student,
        mistake_record: mistake,
        prompt_version: "v1",
        status: MistakeGuideCard::STATUS_QUEUED,
        created_by_user: fixture[:tutor],
        updated_by_user: fixture[:tutor]
      )

      profile = Memory::LearningMemoryService.find_or_create_profile!(student: student)
      profile.write_manual_zone!(
        manual_notes: "表扬草稿整齐最有效",
        expected_lock_version: 0,
        actor: fixture[:tutor]
      )
      profile.write_ai_zone!(
        ai_summary: {
          "headline" => "既有稳定摘要",
          "learning_rhythm" => "专注度稳定",
          "care_tips" => "继续鼓励分步验算",
          "observations" => []
        },
        ai_evidence_refs: [],
        refreshed_at: 2.days.ago
      )

      # 1) DailyReport mid-flight expiry triggers commit-time guard -> ai_fallback student_not_in_care
      AiGateway.adapter = MidFlightSpyAdapter.new(on_compose: ->(_task) {
        student.update!(care_expires_on: today - 1.day, lifecycle_status: Student::EXPIRED)
      })
      outcome = DailyReports::Publishing.execute_ai_draft!(daily_report_id: report.id)
      assert_equal :not_in_care, outcome
      report.reload
      assert_equal DailyReport::STATUS_AI_FALLBACK, report.status
      assert_equal "student_not_in_care", report.ai_fallback_reason

      # Re-activate student for MistakeGuideCard TOCTOU check
      student.renew!(target_date: today + 20.days, today: today)
      AiGateway.adapter = MidFlightSpyAdapter.new(on_compose: ->(_task) {
        student.archive!
      })
      card_outcome = Mistakes::SocraticGuideService.execute!(guide_card_id: card.id, bypass_cache: true)
      assert_equal :not_in_care, card_outcome
      card.reload
      assert_equal MistakeGuideCard::STATUS_AI_FALLBACK, card.status
      assert_equal MistakeGuideCard::FALLBACK_REASON_STUDENT_NOT_IN_CARE, card.fallback_reason

      # 2) Stateless Memory::ProfileSynthesizer TOCTOU guard: re-activate then expire mid-flight
      student.update!(lifecycle_status: Student::IN_CARE, care_expires_on: today + 20.days, archived_at: nil)
      AiGateway.adapter = MidFlightSpyAdapter.new(on_compose: ->(_task) {
        student.update!(care_expires_on: today - 1.day, lifecycle_status: Student::EXPIRED)
      })
      synth_result = Memory::ProfileSynthesizer.refresh_student!(student_id: student.id, reference_date: today)
      assert_equal "skipped_inactive", synth_result[:status]
      profile.reload
      assert_equal "既有稳定摘要", profile.ai_summary["headline"]
      assert_equal "表扬草稿整齐最有效", profile.manual_notes
      assert_not_nil profile.frozen_at
    end
  ensure
    AiGateway.reset_adapter!
  end

  test "ProfileSynthesizer 15s timeout and inactive freeze centralization preserve existing zones" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 0) do
      fixture = setup_ai_seam_fixture(today: today)
      student = fixture[:student]

      mistake = MistakeRecord.create!(
        campus: fixture[:campus],
        student: student,
        recorded_date: today,
        grade: 3,
        subject: "数学",
        question_summary: "分数比较大小通分漏乘分子",
        knowledge_tags: [ "3年级数学", "分数大小比较" ],
        cause_diagnosis: "仅放大了分母",
        status: MistakeRecord::STATUS_PENDING,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor],
        updated_by_user: fixture[:tutor]
      )
      Memory::LearningMemoryService.sync_snapshots_for_mistakes!(student: student, mistake_records: [ mistake ])

      profile = Memory::LearningMemoryService.find_or_create_profile!(student: student)
      profile.write_manual_zone!(
        manual_notes: "人工备注不可被覆盖",
        expected_lock_version: 0,
        actor: fixture[:tutor]
      )
      profile.write_ai_zone!(
        ai_summary: {
          "headline" => "旧版周报摘要",
          "learning_rhythm" => "稳定",
          "care_tips" => "多肯定过程",
          "observations" => []
        },
        ai_evidence_refs: [],
        refreshed_at: 7.days.ago
      )

      # Timeout via unified Ai::AsyncTaskRunner preserves both zones cleanly
      AiGateway.adapter.simulate_timeout!(:compose_educational_content)
      timeout_outcome = Memory::ProfileSynthesizer.refresh_student!(student_id: student.id, reference_date: today)
      assert_equal "skipped_error", timeout_outcome[:status]
      assert_equal "ai_timeout", timeout_outcome[:error_code]
      profile.reload
      assert_equal "旧版周报摘要", profile.ai_summary["headline"]
      assert_equal "人工备注不可被覆盖", profile.manual_notes

      # Expired student triggers ZERO AiGateway calls and is frozen centrally
      AiGateway.reset_adapter!
      student.update_columns(care_expires_on: today - 1.day)
      pre_calls = AiGateway.adapter.calls.size
      expired_outcome = Memory::ProfileSynthesizer.refresh_student!(student_id: student.id, reference_date: today)
      assert_equal "skipped_inactive", expired_outcome[:status]
      assert_equal pre_calls, AiGateway.adapter.calls.size

      # Renewing automatically unfreezes via StudentTutoringProfile#sync_freeze_state!
      student.renew!(extend_days: 30, today: today)
      assert_nil profile.reload.frozen_at
    end
  end

  private

  def setup_ai_seam_fixture(today: Date.current)
    campus = Campus.create!(name: "青羊核心直营校", address: "青羊大道99号", contact_phone: "028-87654321", status: "open")
    school_class = SchoolClass.create!(campus: campus, school_name: "草堂实验小学", grade: 3, class_number: 4)
    care_group = CareGroup.create!(campus: campus, name: "三年级精进组")

    tutor = User.create!(phone_number: "13800180001", display_name: "王老师", wechat_openid: "openid_tu_ai")
    tutor.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor, campus: campus, care_group: care_group, tutor_name: "王老师", phone_number: tutor.phone_number, active: true)
    care_group.update!(lead_tutor_user: tutor)

    student = Student.create!(
      campus: campus,
      school_class: school_class,
      care_group: care_group,
      full_name: "赵明轩",
      nickname: "轩轩",
      grade: 3,
      care_expires_on: today + 30.days,
      lifecycle_status: Student::IN_CARE
    )

    parent = User.create!(phone_number: "13912345678", display_name: "轩轩妈妈", wechat_openid: "openid_pa_ai")
    parent.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(user: parent, student: student, relation_label: "妈妈", is_primary: true)

    {
      campus: campus,
      school_class: school_class,
      care_group: care_group,
      tutor: tutor,
      student: student,
      parent: parent
    }
  end
end
