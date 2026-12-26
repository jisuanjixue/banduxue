module Memory
  # Pure JSON projection module for the Staff-only Three-Tier Learning Memory (L1/L2/L3)
  # and Dual-Zone Student Tutoring Profile. Never exposed to Parent or Guest endpoints.
  # All SQL filtering, L3 -> L2 -> L1 graph resolution, and observation feedback-status
  # derivation live in `Memory::AuditQuery`.
  module Serializers
    module_function

    def mastery_tier_label(score)
      val = score.to_f
      if val >= 80.0
        "巩固稳健"
      elsif val >= 50.0
        "持续巩固"
      else
        "重点跟进"
      end
    end

    def knowledge_snapshot(snapshot)
      score = snapshot.mastery_score.to_f.round(2)
      {
        id: snapshot.id,
        campus_id: snapshot.campus_id,
        student_id: snapshot.student_id,
        subject: snapshot.subject,
        knowledge_code: snapshot.knowledge_code,
        knowledge_label: snapshot.knowledge_label,
        total_mistakes_count: snapshot.total_mistakes_count,
        review_pass_count: snapshot.review_pass_count,
        review_fail_count: snapshot.review_fail_count,
        mastery_score: score,
        mastery_tier_label: mastery_tier_label(score),
        evidence_mistake_ids: Array(snapshot.evidence_mistake_ids).map(&:to_i),
        evidence_event_ids: Array(snapshot.evidence_event_ids).map(&:to_i),
        last_evaluated_at: snapshot.last_evaluated_at&.iso8601
      }
    end

    def revision(rev)
      {
        id: rev.id,
        lock_version_before: rev.lock_version_before,
        lock_version_after: rev.lock_version_after,
        previous_notes: rev.previous_notes.to_s,
        new_notes: rev.new_notes.to_s,
        change_reason: rev.change_reason,
        editor_user_id: rev.editor_user_id,
        editor_name: Display::Formatting.user_name(rev.editor_user, fallback: "辅导老师"),
        recorded_at: rev.recorded_at&.iso8601
      }
    end

    def feedback(fb)
      {
        id: fb.id,
        insight_key: fb.insight_key,
        insight_snapshot: fb.insight_snapshot.to_s,
        feedback_type: fb.feedback_type,
        feedback_type_label: fb.feedback_type_label,
        correction_note: fb.correction_note.to_s,
        ai_version_at_feedback: fb.ai_version_at_feedback,
        submitted_by_user_id: fb.submitted_by_user_id,
        submitted_by_name: Display::Formatting.user_name(fb.submitted_by_user, fallback: "辅导老师"),
        recorded_at: fb.recorded_at&.iso8601
      }
    end

    def tutoring_profile_payload(student:, profile:, snapshots:, revisions:, feedbacks:, observations:, today: Date.current)
      readonly_frozen = !student.in_care_on?(today: today) || profile&.frozen_at.present?
      raw_summary = (profile&.ai_summary || {}).deep_stringify_keys

      {
        student: Students::Serializer.brief(student, today: today, include_contact_phone: true),
        readonly_frozen: readonly_frozen,
        frozen_at: profile&.frozen_at&.iso8601,
        readonly_expired_notice: readonly_frozen ? Students::Serializer.expired_readonly_notice(student, archive_label: "历史三层学情记忆与双区学员辅学画像档案", today: today) : nil,
        manual_zone: {
          title: "老师人工固定备注区",
          priority_notice: "最高优先级 · AI 定时刷新绝不覆盖，拼装日报/周报/练习卷提示词时优先遵照",
          manual_notes: profile&.manual_notes.to_s,
          lock_version: profile&.manual_lock_version.to_i,
          updated_by_user_id: profile&.manual_updated_by_user_id,
          updated_by_name: profile&.manual_updated_by_user ? Display::Formatting.user_name(profile.manual_updated_by_user, fallback: "辅导老师") : nil,
          updated_at: profile&.manual_updated_at&.iso8601,
          max_length: StudentTutoringProfile::MAX_MANUAL_NOTES_LENGTH,
          revisions_count: revisions.size,
          revisions: revisions.map { |rev| revision(rev) }
        },
        ai_zone: {
          title: "AI 自动综合区",
          readonly_notice: "由系统按周异步综合近 28 天 L2 快照与近 14 天 L1 事实，每条观察均可溯源并支持一键纠偏",
          ai_version: profile&.ai_version.to_i,
          refreshed_at: profile&.ai_refreshed_at&.iso8601,
          headline: raw_summary["headline"].to_s,
          learning_rhythm: raw_summary["learning_rhythm"].to_s,
          care_tips: raw_summary["care_tips"].to_s,
          window: raw_summary["window"] || {
            "l2_days" => StudentTutoringProfile::L2_WINDOW_DAYS,
            "l1_days" => StudentTutoringProfile::L1_WINDOW_DAYS
          },
          incorporated_feedback_ids: Array(raw_summary["incorporated_feedback_ids"]).map(&:to_i),
          observations: observations,
          evidence_refs: Array(profile&.ai_evidence_refs),
          feedbacks: feedbacks.map { |fb| feedback(fb) }
        },
        l2_snapshots: snapshots.map { |snap| knowledge_snapshot(snap) },
        available_feedback_types: StudentProfileFeedback::FEEDBACK_TYPES.map do |code|
          { code: code, label: StudentProfileFeedback::FEEDBACK_TYPE_LABELS.fetch(code) }
        end
      }
    end

    def audit_payload(
      student:,
      profile:,
      filters:,
      observations_trace:,
      audited_snapshots:,
      mistakes:,
      events:,
      feedbacks:,
      revisions:,
      daily_reports:,
      attendance_records:,
      student_homework_tasks:,
      today: Date.current
    )
      readonly_frozen = !student.in_care_on?(today: today) || profile&.frozen_at.present?

      {
        student: Students::Serializer.brief(student, today: today, include_contact_phone: true),
        readonly_frozen: readonly_frozen,
        frozen_at: profile&.frozen_at&.iso8601,
        readonly_expired_notice: readonly_frozen ? Students::Serializer.expired_readonly_notice(student, archive_label: "历史三层学情记忆与双区学员辅学画像档案", today: today) : nil,
        filters: filters,
        l3_profile: {
          id: profile&.id,
          frozen_at: profile&.frozen_at&.iso8601,
          ai_version: profile&.ai_version.to_i,
          ai_refreshed_at: profile&.ai_refreshed_at&.iso8601,
          manual_lock_version: profile&.manual_lock_version.to_i,
          manual_updated_at: profile&.manual_updated_at&.iso8601,
          manual_updated_by_name: profile&.manual_updated_by_user ? Display::Formatting.user_name(profile.manual_updated_by_user, fallback: "辅导老师") : nil,
          ai_summary: profile&.ai_summary || {},
          ai_evidence_refs: Array(profile&.ai_evidence_refs),
          observations_trace: observations_trace
        },
        l2_snapshots: audited_snapshots,
        l1_facts: {
          mistake_records: mistakes.map { |m| audit_mistake(m) },
          review_events: events.map { |e| Mistakes::Serializers.review_event(e) },
          profile_feedbacks: feedbacks.map { |fb| feedback(fb) },
          manual_note_revisions: revisions.map { |rev| revision(rev) },
          daily_reports: daily_reports.map { |r| audit_daily_report(r) },
          attendance_records: attendance_records.map { |a| audit_attendance_record(a) },
          student_homework_tasks: student_homework_tasks.map { |t| audit_homework_task(t) }
        },
        evidence_counts: {
          l2_snapshots: audited_snapshots.size,
          l1_mistakes: mistakes.size,
          l1_review_events: events.size,
          l1_feedbacks: feedbacks.size,
          l1_daily_reports: daily_reports.size,
          l1_attendance_records: attendance_records.size,
          l1_homework_tasks: student_homework_tasks.size,
          manual_revisions: revisions.size
        }
      }
    end

    def audit_daily_report(report)
      {
        id: report.id,
        report_date: report.report_date.iso8601,
        status: report.status,
        status_label: report.status_label,
        ai_highlight: report.ai_highlight.to_s,
        tutor_notes: report.tutor_notes.to_s,
        sent_at: report.sent_at&.iso8601
      }
    end

    def audit_attendance_record(record)
      {
        id: record.id,
        attendance_date: record.attendance_date.iso8601,
        status: record.status,
        arrived_at: record.arrived_at&.iso8601,
        departed_at: record.departed_at&.iso8601
      }
    end

    def audit_homework_task(task)
      {
        id: task.id,
        homework_date: task.homework_date.iso8601,
        subject: task.subject,
        title: task.title,
        task_kind: task.task_kind,
        status: task.status,
        status_label: task.status_label,
        duration_minutes: task.duration_minutes,
        exempt: task.exempt?
      }
    end

    def audit_mistake(record)
      {
        id: record.id,
        recorded_date: record.recorded_date.iso8601,
        subject: record.subject,
        knowledge_tags: Array(record.knowledge_tags),
        question_summary: record.question_summary,
        cause_diagnosis: record.cause_diagnosis,
        status: record.status,
        status_label: record.status_label,
        review_stage: record.review_stage,
        review_stage_label: record.review_stage_label,
        review_retry_count: record.review_retry_count,
        mastery_evidence_count: record.mastery_evidence_count
      }
    end
  end
end
