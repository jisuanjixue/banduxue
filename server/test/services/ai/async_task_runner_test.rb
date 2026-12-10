require "test_helper"

class AiAsyncTaskRunnerTest < ActiveSupport::TestCase
  test "enforces AI-only timeout boundary, CAS stale-status protection, short-circuit halting, and 3-way failure classification" do
    fixture = create_student_fixture
    report = create_generating_growth_report(fixture[:student], operator: fixture[:tutor])

    # 1) Stale-status CAS protection: if a human changes the report to ready_for_review while AI is running,
    #    the slow job returns :stale and NEVER overwrites the human edit.
    outcome = Ai::AsyncTaskRunner.run(
      model_class: GrowthReport,
      record_id: report.id,
      expected_status: GrowthReport::STATUS_AI_GENERATING,
      ai_call: ->(_rec, _prep) {
        GrowthReport.where(id: report.id).update_all(
          status: GrowthReport::STATUS_READY_FOR_REVIEW,
          ai_summary: "老师已手动填入标准模板"
        )
        { summary: "慢任务返回的新评语" }
      },
      on_commit: ->(locked, parsed, _extra, _prep) {
        locked.update!(ai_summary: parsed[:summary])
      },
      on_failure: ->(_locked, _kind, _err, _prep) { flunk("should not fail") }
    )
    assert_equal :stale, outcome
    assert_equal "老师已手动填入标准模板", report.reload.ai_summary

    # 2) Timeout strictly wraps AI call -> classified as :timeout
    report.update!(status: GrowthReport::STATUS_AI_GENERATING, ai_fallback_reason: nil)
    recorded_kind = nil
    outcome = Ai::AsyncTaskRunner.run(
      model_class: GrowthReport,
      record_id: report.id,
      expected_status: GrowthReport::STATUS_AI_GENERATING,
      ai_call: ->(_rec, _prep) { raise AiGateway::TimeoutError, "simulated timeout" },
      on_commit: ->(*) { flunk("should not commit") },
      on_failure: ->(locked, kind, _err, _prep) {
        recorded_kind = kind
        locked.update!(status: GrowthReport::STATUS_AI_FALLBACK, ai_fallback_reason: kind.to_s)
      }
    )
    assert_equal :failed, outcome
    assert_equal :timeout, recorded_kind
    assert_equal "timeout", report.reload.ai_fallback_reason

    # 3) Post-AI WeChat moderation runs OUTSIDE AI timeout: unsafe output -> :content_safety
    report.update!(status: GrowthReport::STATUS_AI_GENERATING, ai_fallback_reason: nil)
    recorded_kind = nil
    outcome = Ai::AsyncTaskRunner.run(
      model_class: GrowthReport,
      record_id: report.id,
      expected_status: GrowthReport::STATUS_AI_GENERATING,
      ai_call: ->(_rec, _prep) { { summary: "包含违规代写保过广告" } },
      moderate_texts: ->(_rec, parsed, _prep) { [ parsed[:summary] ] },
      moderation_context: ->(rec, _prep) { { user: rec.operator_user, student: rec.student, campus_id: rec.campus_id } },
      on_commit: ->(*) { flunk("should not commit unsafe text") },
      on_failure: ->(locked, kind, _err, _prep) {
        recorded_kind = kind
        locked.update!(status: GrowthReport::STATUS_AI_FALLBACK, ai_fallback_reason: kind.to_s)
      }
    )
    assert_equal :failed, outcome
    assert_equal :content_safety, recorded_kind
    assert_equal "content_safety", report.reload.ai_fallback_reason

    # 4) Invalid AI output -> :error
    report.update!(status: GrowthReport::STATUS_AI_GENERATING, ai_fallback_reason: nil)
    recorded_kind = nil
    outcome = Ai::AsyncTaskRunner.run(
      model_class: GrowthReport,
      record_id: report.id,
      expected_status: GrowthReport::STATUS_AI_GENERATING,
      ai_call: ->(_rec, _prep) { raise AiGateway::InvalidResponseError, "empty payload" },
      on_commit: ->(*) { flunk("should not commit") },
      on_failure: ->(locked, kind, _err, _prep) {
        recorded_kind = kind
        locked.update!(status: GrowthReport::STATUS_AI_FALLBACK, ai_fallback_reason: kind.to_s)
      }
    )
    assert_equal :failed, outcome
    assert_equal :error, recorded_kind
    assert_equal "error", report.reload.ai_fallback_reason

    # 5) Short-circuit halt commits cleanly under row lock without invoking on_failure
    report.update!(status: GrowthReport::STATUS_AI_GENERATING, ai_fallback_reason: nil)
    outcome = Ai::AsyncTaskRunner.run(
      model_class: GrowthReport,
      record_id: report.id,
      expected_status: GrowthReport::STATUS_AI_GENERATING,
      before_ai: ->(_rec) {
        Ai::AsyncTaskRunner.halt! { |locked, _prep| locked.update!(status: GrowthReport::STATUS_READY_FOR_REVIEW, ai_summary: "短路终态") }
      },
      ai_call: ->(*) { flunk("ai_call should not run after halt!") },
      on_commit: ->(*) { flunk("on_commit should not run after halt!") },
      on_failure: ->(*) { flunk("on_failure should not run after halt!") }
    )
    assert_equal :halted, outcome
    assert_equal "短路终态", report.reload.ai_summary
  end

  test "ContentModerationGuard resolves real staff openid along priority chain and defers cleanly when unattended with no real openid" do
    fixture = create_student_fixture
    student = fixture[:student]
    campus = fixture[:campus]

    # No staff has wechat_openid yet + actor is nil + allow_deferred_when_no_openid: true -> deferred
    assert_nil Security::ContentModerationGuard.resolve_openid(
      user: nil,
      student: student,
      campus_id: campus.id,
      allow_deferred_when_no_openid: true
    )
    res = Security::ContentModerationGuard.verify_texts!(
      values: [ "正常成长评语" ],
      user: nil,
      student: student,
      campus_id: campus.id,
      allow_deferred_when_no_openid: true
    )
    assert_equal({ safe: true, deferred: true }, res)

    # Manager has real openid -> resolved as fallback #4
    fixture[:manager].update!(wechat_openid: "openid_mgr_real")
    assert_equal "openid_mgr_real", Security::ContentModerationGuard.resolve_openid(
      user: nil, student: student, campus_id: campus.id, allow_deferred_when_no_openid: true
    )

    # Active campus tutor has real openid -> takes precedence over manager (#3)
    fixture[:tutor].update!(wechat_openid: "openid_tutor_real")
    assert_equal "openid_tutor_real", Security::ContentModerationGuard.resolve_openid(
      user: nil, student: student, campus_id: campus.id, allow_deferred_when_no_openid: true
    )

    # Lead tutor on CareGroup has real openid -> takes precedence (#2)
    lead_tutor = User.create!(phone_number: "13800009509", display_name: "主教老师", wechat_openid: "openid_lead_real")
    lead_tutor.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(campus: campus, care_group: student.care_group, user: lead_tutor, tutor_name: "主教老师", phone_number: "13800009509", active: true)
    student.care_group.update!(lead_tutor_user: lead_tutor)
    assert_equal "openid_lead_real", Security::ContentModerationGuard.resolve_openid(
      user: nil, student: student, campus_id: campus.id, allow_deferred_when_no_openid: true
    )

    # Explicit actor with real openid -> highest priority (#1)
    assert_equal "openid_tutor_real", Security::ContentModerationGuard.resolve_openid(
      user: fixture[:tutor], student: student, campus_id: campus.id, allow_deferred_when_no_openid: true
    )
  end

  private

  def create_student_fixture
    campus = Campus.create!(name: "执行器测试校区", address: "测试路 1 号", contact_phone: "13800009500")
    school_class = campus.school_classes.create!(school_name: "测试小学", grade: 3, class_number: 1)
    care_group = campus.care_groups.create!(name: "测试晚托组", grade_band_description: "1-6年级")

    manager = User.create!(phone_number: "13800009501", display_name: "测试店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus, tutor_name: "测试辅导老师", phone_number: "13800009502", care_group: care_group
    )
    tutor = User.find_by!(phone_number: "13800009502")

    student = Student.create!(
      campus: campus, school_class: school_class, care_group: care_group,
      full_name: "张小宇", nickname: "小宇", grade: 3, care_expires_on: Date.current + 30.days
    )

    { campus: campus, manager: manager, tutor: tutor, student: student }
  end

  def create_generating_growth_report(student, operator:)
    GrowthReport.create!(
      campus_id: student.campus_id,
      student_id: student.id,
      period_type: GrowthReport::PERIOD_WEEKLY,
      period_start_on: Date.current - 6.days,
      period_end_on: Date.current,
      status: GrowthReport::STATUS_AI_GENERATING,
      title: "小宇 · 周度成长报告",
      stats_snapshot: {},
      operator_user: operator
    )
  end
end
