module Memory
  # Dedicated JSON serializers for the Staff-only Three-Tier Learning Memory (L1/L2/L3)
  # and Dual-Zone Student Tutoring Profile. Never exposed to Parent or Guest endpoints.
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

    def decorate_observations(profile:, feedbacks:)
      raw_summary = (profile&.ai_summary || {}).deep_stringify_keys
      raw_observations = Array(raw_summary["observations"])
      current_ai_version = profile&.ai_version.to_i
      incorporated_ids = Array(raw_summary["incorporated_feedback_ids"]).map(&:to_i)

      feedbacks_by_key = feedbacks.group_by(&:insight_key)

      raw_observations.each_with_index.map do |obs, idx|
        item = obs.is_a?(Hash) ? obs.deep_stringify_keys : {}
        key = item["key"].to_s.presence || "obs_#{idx + 1}"
        key_feedbacks = feedbacks_by_key[key] || []
        latest_fb = key_feedbacks.first

        obs_snapshot_ids = Array(item["evidence_snapshot_ids"]).map(&:to_i).uniq
        obs_event_ids = Array(item["evidence_event_ids"]).map(&:to_i).uniq
        obs_mistake_ids = Array(item["evidence_mistake_ids"]).map(&:to_i).uniq
        obs_feedback_ids = (Array(item["evidence_feedback_ids"]).map(&:to_i) + (incorporated_ids & key_feedbacks.map(&:id))).uniq

        pending_correction = latest_fb.present? && latest_fb.ai_version_at_feedback >= current_ai_version
        incorporated = obs_feedback_ids.any? || (latest_fb.present? && current_ai_version > latest_fb.ai_version_at_feedback)
        corrected = pending_correction || latest_fb.present?

        feedback_status =
          if pending_correction
            "corrected_pending_refresh"
          elsif incorporated
            "incorporated"
          else
            "none"
          end

        {
          key: key,
          category: item["category"].to_s.presence || "learning_pattern",
          title: item["title"].to_s,
          detail: item["detail"].to_s,
          evidence_snapshot_ids: obs_snapshot_ids,
          evidence_event_ids: obs_event_ids,
          evidence_mistake_ids: obs_mistake_ids,
          evidence_feedback_ids: obs_feedback_ids,
          evidence_snapshot_count: obs_snapshot_ids.size,
          evidence_event_count: obs_event_ids.size,
          corrected: corrected,
          feedback_status: feedback_status,
          latest_feedback: latest_fb ? feedback(latest_fb) : nil
        }
      end
    end

    def tutoring_profile_payload(student:, profile:, snapshots:, revisions:, feedbacks:, today: Date.current)
      readonly_frozen = !student.in_care_on?(today: today) || profile&.frozen_at.present?
      raw_summary = (profile&.ai_summary || {}).deep_stringify_keys
      observations = decorate_observations(profile: profile, feedbacks: feedbacks)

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
          window: raw_summary["window"] || { "l2_days" => 28, "l1_days" => 14 },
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
      snapshots:,
      mistakes_by_id:,
      events_by_id:,
      feedbacks:,
      revisions:,
      daily_reports: [],
      attendance_records: [],
      student_homework_tasks: [],
      filters: {},
      today: Date.current
    )
      readonly_frozen = !student.in_care_on?(today: today) || profile&.frozen_at.present?
      snapshots_by_id = snapshots.index_by(&:id)
      observations = decorate_observations(profile: profile, feedbacks: feedbacks)

      evidence_type = filters[:evidence_type].presence
      evidence_id = filters[:evidence_id].present? ? filters[:evidence_id].to_i : nil
      snapshot_id = filters[:snapshot_id].present? ? filters[:snapshot_id].to_i : nil
      insight_key = filters[:insight_key].to_s.strip.presence

      all_mistakes = mistakes_by_id.values.sort_by { |m| [ -m.recorded_date.jd, -m.id ] }
      all_events = events_by_id.values.sort_by { |e| [ -e.recorded_at.to_i, -e.id ] }
      all_feedbacks = Array(feedbacks)
      all_revisions = Array(revisions)
      all_daily_reports = Array(daily_reports).sort_by { |r| [ -r.report_date.jd, -r.id ] }
      all_attendance_records = Array(attendance_records).sort_by { |a| [ -a.attendance_date.jd, -a.id ] }
      all_homework_tasks = Array(student_homework_tasks).sort_by { |t| [ -t.homework_date.jd, -t.id ] }

      filtered_snapshots = snapshots
      filtered_observations = observations
      filtered_mistakes = all_mistakes
      filtered_events = all_events
      filtered_feedbacks = all_feedbacks
      filtered_revisions = all_revisions
      filtered_daily_reports = all_daily_reports
      filtered_attendance_records = all_attendance_records
      filtered_homework_tasks = all_homework_tasks

      if insight_key.present?
        filtered_observations = filtered_observations.select { |o| o[:key] == insight_key }
      end

      if snapshot_id.present?
        filtered_snapshots = filtered_snapshots.select { |s| s.id == snapshot_id }
      end

      case evidence_type
      when "knowledge_snapshot"
        if snapshot_id.present?
          filtered_observations = filtered_observations.select { |o| o[:evidence_snapshot_ids].include?(snapshot_id) } if insight_key.blank?
          linked_m_ids = filtered_snapshots.flat_map { |s| Array(s.evidence_mistake_ids).map(&:to_i) }.uniq
          linked_e_ids = filtered_snapshots.flat_map { |s| Array(s.evidence_event_ids).map(&:to_i) }.uniq
          filtered_mistakes = linked_m_ids.filter_map { |mid| mistakes_by_id[mid] }
          filtered_events = linked_e_ids.filter_map { |eid| events_by_id[eid] }
          filtered_feedbacks = []
          filtered_revisions = []
          filtered_daily_reports = []
          filtered_attendance_records = []
          filtered_homework_tasks = []
        else
          filtered_revisions = []
          filtered_daily_reports = []
          filtered_attendance_records = []
          filtered_homework_tasks = []
        end
      when "mistake_review_event"
        filtered_events = evidence_id.present? ? all_events.select { |e| e.id == evidence_id } : all_events
        filtered_snapshots = evidence_id.present? ? filtered_snapshots.select { |s| Array(s.evidence_event_ids).map(&:to_i).include?(evidence_id) } : []
        if evidence_id.present? && insight_key.blank?
          matched_snap_ids = filtered_snapshots.map(&:id)
          filtered_observations = filtered_observations.select do |o|
            o[:evidence_event_ids].include?(evidence_id) || (o[:evidence_snapshot_ids] & matched_snap_ids).any?
          end
        elsif insight_key.blank?
          filtered_observations = []
        end
        filtered_mistakes = []
        filtered_feedbacks = []
        filtered_revisions = []
        filtered_daily_reports = []
        filtered_attendance_records = []
        filtered_homework_tasks = []
      when "mistake_record"
        filtered_mistakes = evidence_id.present? ? all_mistakes.select { |m| m.id == evidence_id } : all_mistakes
        filtered_snapshots = evidence_id.present? ? filtered_snapshots.select { |s| Array(s.evidence_mistake_ids).map(&:to_i).include?(evidence_id) } : []
        if evidence_id.present? && insight_key.blank?
          matched_snap_ids = filtered_snapshots.map(&:id)
          filtered_observations = filtered_observations.select do |o|
            o[:evidence_mistake_ids].include?(evidence_id) || (o[:evidence_snapshot_ids] & matched_snap_ids).any?
          end
        elsif insight_key.blank?
          filtered_observations = []
        end
        filtered_events = []
        filtered_feedbacks = []
        filtered_revisions = []
        filtered_daily_reports = []
        filtered_attendance_records = []
        filtered_homework_tasks = []
      when "profile_feedback"
        filtered_feedbacks = evidence_id.present? ? all_feedbacks.select { |fb| fb.id == evidence_id } : all_feedbacks
        filtered_snapshots = []
        if evidence_id.present? && insight_key.blank?
          matched_fb_keys = filtered_feedbacks.map(&:insight_key)
          filtered_observations = filtered_observations.select do |o|
            matched_fb_keys.include?(o[:key]) || o[:evidence_feedback_ids].include?(evidence_id)
          end
        elsif insight_key.blank?
          filtered_observations = []
        end
        filtered_mistakes = []
        filtered_events = []
        filtered_revisions = []
        filtered_daily_reports = []
        filtered_attendance_records = []
        filtered_homework_tasks = []
      when "daily_report"
        filtered_daily_reports = evidence_id.present? ? all_daily_reports.select { |r| r.id == evidence_id } : all_daily_reports
        filtered_snapshots = []
        filtered_observations = [] if insight_key.blank?
        filtered_mistakes = []
        filtered_events = []
        filtered_feedbacks = []
        filtered_revisions = []
        filtered_attendance_records = []
        filtered_homework_tasks = []
      when "attendance_record"
        filtered_attendance_records = evidence_id.present? ? all_attendance_records.select { |a| a.id == evidence_id } : all_attendance_records
        filtered_snapshots = []
        filtered_observations = [] if insight_key.blank?
        filtered_mistakes = []
        filtered_events = []
        filtered_feedbacks = []
        filtered_revisions = []
        filtered_daily_reports = []
        filtered_homework_tasks = []
      when "student_homework_task"
        filtered_homework_tasks = evidence_id.present? ? all_homework_tasks.select { |t| t.id == evidence_id } : all_homework_tasks
        filtered_snapshots = []
        filtered_observations = [] if insight_key.blank?
        filtered_mistakes = []
        filtered_events = []
        filtered_feedbacks = []
        filtered_revisions = []
        filtered_daily_reports = []
        filtered_attendance_records = []
      end

      observations_trace = filtered_observations.map do |obs|
        linked_snapshots = obs[:evidence_snapshot_ids].filter_map { |sid| snapshots_by_id[sid] }
        derived_mistake_ids = (
          obs[:evidence_mistake_ids] +
          linked_snapshots.flat_map { |s| Array(s.evidence_mistake_ids).map(&:to_i) }
        ).uniq
        derived_event_ids = (
          obs[:evidence_event_ids] +
          linked_snapshots.flat_map { |s| Array(s.evidence_event_ids).map(&:to_i) }
        ).uniq
        linked_feedbacks = all_feedbacks.select do |fb|
          fb.insight_key == obs[:key] || obs[:evidence_feedback_ids].include?(fb.id)
        end

        obs.merge(
          l2_snapshots: linked_snapshots.map { |s| knowledge_snapshot(s) },
          l1_mistakes: derived_mistake_ids.filter_map { |mid| mistakes_by_id[mid] }.map { |m| audit_mistake(m) },
          l1_review_events: derived_event_ids.filter_map { |eid| events_by_id[eid] }.map { |e| Mistakes::Serializers.review_event(e) },
          l1_feedbacks: linked_feedbacks.map { |fb| feedback(fb) }
        )
      end

      audited_snapshots = filtered_snapshots.map do |snap|
        m_ids = Array(snap.evidence_mistake_ids).map(&:to_i)
        e_ids = Array(snap.evidence_event_ids).map(&:to_i)
        knowledge_snapshot(snap).merge(
          l1_mistakes: m_ids.filter_map { |mid| mistakes_by_id[mid] }.map { |m| audit_mistake(m) },
          l1_review_events: e_ids.filter_map { |eid| events_by_id[eid] }.map { |e| Mistakes::Serializers.review_event(e) }
        )
      end

      {
        student: Students::Serializer.brief(student, today: today, include_contact_phone: true),
        readonly_frozen: readonly_frozen,
        frozen_at: profile&.frozen_at&.iso8601,
        readonly_expired_notice: readonly_frozen ? Students::Serializer.expired_readonly_notice(student, archive_label: "历史三层学情记忆与双区学员辅学画像档案", today: today) : nil,
        filters: {
          snapshot_id: snapshot_id,
          insight_key: insight_key,
          evidence_type: evidence_type,
          evidence_id: evidence_id
        },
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
          mistake_records: filtered_mistakes.map { |m| audit_mistake(m) },
          review_events: filtered_events.map { |e| Mistakes::Serializers.review_event(e) },
          profile_feedbacks: filtered_feedbacks.map { |fb| feedback(fb) },
          manual_note_revisions: filtered_revisions.map { |rev| revision(rev) },
          daily_reports: filtered_daily_reports.map { |r| audit_daily_report(r) },
          attendance_records: filtered_attendance_records.map { |a| audit_attendance_record(a) },
          student_homework_tasks: filtered_homework_tasks.map { |t| audit_homework_task(t) }
        },
        evidence_counts: {
          l2_snapshots: audited_snapshots.size,
          l1_mistakes: filtered_mistakes.size,
          l1_review_events: filtered_events.size,
          l1_feedbacks: filtered_feedbacks.size,
          l1_daily_reports: filtered_daily_reports.size,
          l1_attendance_records: filtered_attendance_records.size,
          l1_homework_tasks: filtered_homework_tasks.size,
          manual_revisions: filtered_revisions.size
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
