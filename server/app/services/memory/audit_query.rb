module Memory
  # @api private
  # Dedicated L3 -> L2 -> L1 traceable learning memory audit query & observation-status
  # derivation module backing `Memory::LearningMemoryService.audit_memory`.
  #
  # Pushes `evidence_type` / `evidence_id` / `snapshot_id` / `insight_key` filtering BEFORE
  # SQL execution so filtered audit lookups query only the required L1/L2 tables instead of
  # loading all 8 tables and discarding 6 in the serializer.
  class AuditQuery
    SUPPORTED_EVIDENCE_TYPES = %w[
      knowledge_snapshot
      mistake_review_event
      mistake_record
      profile_feedback
      daily_report
      attendance_record
      student_homework_task
    ].freeze

    class << self
      # Derives per-observation feedback lifecycle status (`corrected_pending_refresh` vs
      # `incorporated` vs `none`) and normalized evidence ID lists from L3 AI summary + L1 feedbacks.
      def decorate_observations(profile:, feedbacks:)
        raw_summary = (profile&.ai_summary || {}).deep_stringify_keys
        raw_observations = Array(raw_summary["observations"])
        current_ai_version = profile&.ai_version.to_i
        incorporated_ids = Array(raw_summary["incorporated_feedback_ids"]).map(&:to_i)
        feedbacks_by_key = Array(feedbacks).group_by(&:insight_key)

        raw_observations.each_with_index.map do |obs, idx|
          item = obs.is_a?(Hash) ? obs.deep_stringify_keys : {}
          key = item["key"].to_s.presence || "obs_#{idx + 1}"
          key_feedbacks = feedbacks_by_key[key] || []
          latest_fb = key_feedbacks.first

          obs_snapshot_ids = Array(item["evidence_snapshot_ids"]).map(&:to_i).uniq
          obs_event_ids = Array(item["evidence_event_ids"]).map(&:to_i).uniq
          obs_mistake_ids = Array(item["evidence_mistake_ids"]).map(&:to_i).uniq
          obs_feedback_ids = (
            Array(item["evidence_feedback_ids"]).map(&:to_i) +
            (incorporated_ids & key_feedbacks.map(&:id))
          ).uniq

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
            latest_feedback: latest_fb ? Memory::Serializers.feedback(latest_fb) : nil
          }
        end
      end

      def call(student:, snapshot_id: nil, insight_key: nil, evidence_type: nil, evidence_id: nil, today: Date.current)
        normalized_evidence_type = normalize_evidence_type!(evidence_type)
        parsed_evidence_id = parse_optional_positive_id!(evidence_id, code: "invalid_evidence_id", label: "证据编号")
        parsed_snapshot_id = parse_optional_positive_id!(snapshot_id, code: "invalid_snapshot_id", label: "知识点快照编号")
        clean_insight_key = insight_key.to_s.strip.presence
        effective_snapshot_id =
          parsed_snapshot_id || (normalized_evidence_type == "knowledge_snapshot" ? parsed_evidence_id : nil)

        profile = StudentTutoringProfile.includes(:manual_updated_by_user).find_by(student_id: student.id)

        result =
          if normalized_evidence_type.nil?
            execute_unfiltered(
              student: student,
              profile: profile,
              snapshot_id: effective_snapshot_id,
              insight_key: clean_insight_key
            )
          else
            execute_filtered(
              student: student,
              profile: profile,
              evidence_type: normalized_evidence_type,
              evidence_id: parsed_evidence_id,
              snapshot_id: effective_snapshot_id,
              insight_key: clean_insight_key
            )
          end

        Memory::Serializers.audit_payload(
          student: student,
          profile: profile,
          filters: {
            snapshot_id: effective_snapshot_id,
            insight_key: clean_insight_key,
            evidence_type: normalized_evidence_type,
            evidence_id: parsed_evidence_id
          },
          observations_trace: result[:observations_trace],
          audited_snapshots: result[:audited_snapshots],
          mistakes: result[:mistakes],
          events: result[:events],
          feedbacks: result[:feedbacks],
          revisions: result[:revisions],
          daily_reports: result[:daily_reports],
          attendance_records: result[:attendance_records],
          student_homework_tasks: result[:student_homework_tasks],
          today: today
        )
      end

      private

      def execute_unfiltered(student:, profile:, snapshot_id:, insight_key:)
        snapshots = student.student_knowledge_snapshots.weakest_first.to_a
        revisions = student.student_tutoring_profile_revisions.includes(:editor_user).recent_first.limit(20).to_a
        feedbacks = student.student_profile_feedbacks.includes(:submitted_by_user).recent_first.limit(30).to_a
        daily_reports = student.daily_reports.order(report_date: :desc, id: :desc).limit(30).to_a
        attendance_records = student.attendance_records.order(attendance_date: :desc, id: :desc).limit(30).to_a
        homework_tasks = student.student_homework_tasks.order(homework_date: :desc, id: :desc).limit(50).to_a

        mistakes_by_id = student.mistake_records.recent_first.limit(100).index_by(&:id)
        events_by_id = student.mistake_review_events.includes(:operator_user).recent_first.limit(150).index_by(&:id)

        filtered_snapshots = snapshot_id.present? ? snapshots.select { |s| s.id == snapshot_id } : snapshots
        observations = decorate_observations(profile: profile, feedbacks: feedbacks)
        filtered_observations = insight_key.present? ? observations.select { |o| o[:key] == insight_key } : observations

        backfill_referenced_l1!(
          student: student,
          snapshots: snapshots,
          observations: filtered_observations,
          mistakes_by_id: mistakes_by_id,
          events_by_id: events_by_id
        )

        assemble_graph(
          snapshots_by_id: snapshots.index_by(&:id),
          filtered_observations: filtered_observations,
          filtered_snapshots: filtered_snapshots,
          mistakes_by_id: mistakes_by_id,
          events_by_id: events_by_id,
          all_feedbacks: feedbacks,
          filtered_mistakes: sort_mistakes(mistakes_by_id.values),
          filtered_events: sort_events(events_by_id.values),
          filtered_feedbacks: feedbacks,
          filtered_revisions: revisions,
          filtered_daily_reports: daily_reports,
          filtered_attendance_records: attendance_records,
          filtered_homework_tasks: homework_tasks
        )
      end

      def execute_filtered(student:, profile:, evidence_type:, evidence_id:, snapshot_id:, insight_key:)
        case evidence_type
        when "knowledge_snapshot"
          execute_knowledge_snapshot_filter(student: student, profile: profile, snapshot_id: snapshot_id, insight_key: insight_key)
        when "mistake_review_event"
          execute_mistake_review_event_filter(student: student, profile: profile, evidence_id: evidence_id, snapshot_id: snapshot_id, insight_key: insight_key)
        when "mistake_record"
          execute_mistake_record_filter(student: student, profile: profile, evidence_id: evidence_id, snapshot_id: snapshot_id, insight_key: insight_key)
        when "profile_feedback"
          execute_profile_feedback_filter(student: student, profile: profile, evidence_id: evidence_id, insight_key: insight_key)
        when "daily_report", "attendance_record", "student_homework_task"
          execute_single_l1_table_filter(
            student: student,
            profile: profile,
            evidence_type: evidence_type,
            evidence_id: evidence_id,
            insight_key: insight_key
          )
        end
      end

      def execute_knowledge_snapshot_filter(student:, profile:, snapshot_id:, insight_key:)
        snapshots = student.student_knowledge_snapshots.weakest_first.to_a
        filtered_snapshots = snapshot_id.present? ? snapshots.select { |s| s.id == snapshot_id } : snapshots
        feedbacks = student.student_profile_feedbacks.includes(:submitted_by_user).recent_first.limit(30).to_a

        observations = decorate_observations(profile: profile, feedbacks: feedbacks)
        filtered_observations =
          if insight_key.present?
            observations.select { |o| o[:key] == insight_key }
          elsif snapshot_id.present?
            observations.select { |o| o[:evidence_snapshot_ids].include?(snapshot_id) }
          else
            observations
          end

        if snapshot_id.present?
          mistakes_by_id = {}
          events_by_id = {}
          backfill_referenced_l1!(
            student: student,
            snapshots: snapshots_needed_for_trace(snapshots.index_by(&:id), filtered_snapshots, filtered_observations),
            observations: filtered_observations,
            mistakes_by_id: mistakes_by_id,
            events_by_id: events_by_id
          )
          linked_m_ids = filtered_snapshots.flat_map { |s| Array(s.evidence_mistake_ids).map(&:to_i) }.uniq
          linked_e_ids = filtered_snapshots.flat_map { |s| Array(s.evidence_event_ids).map(&:to_i) }.uniq

          assemble_graph(
            snapshots_by_id: snapshots.index_by(&:id),
            filtered_observations: filtered_observations,
            filtered_snapshots: filtered_snapshots,
            mistakes_by_id: mistakes_by_id,
            events_by_id: events_by_id,
            all_feedbacks: feedbacks,
            filtered_mistakes: linked_m_ids.filter_map { |mid| mistakes_by_id[mid] },
            filtered_events: linked_e_ids.filter_map { |eid| events_by_id[eid] },
            filtered_feedbacks: []
          )
        else
          mistakes_by_id = student.mistake_records.recent_first.limit(100).index_by(&:id)
          events_by_id = student.mistake_review_events.includes(:operator_user).recent_first.limit(150).index_by(&:id)
          backfill_referenced_l1!(
            student: student,
            snapshots: snapshots,
            observations: filtered_observations,
            mistakes_by_id: mistakes_by_id,
            events_by_id: events_by_id
          )

          assemble_graph(
            snapshots_by_id: snapshots.index_by(&:id),
            filtered_observations: filtered_observations,
            filtered_snapshots: filtered_snapshots,
            mistakes_by_id: mistakes_by_id,
            events_by_id: events_by_id,
            all_feedbacks: feedbacks,
            filtered_mistakes: sort_mistakes(mistakes_by_id.values),
            filtered_events: sort_events(events_by_id.values),
            filtered_feedbacks: feedbacks
          )
        end
      end

      def execute_mistake_review_event_filter(student:, profile:, evidence_id:, snapshot_id:, insight_key:)
        filtered_events =
          if evidence_id.present?
            student.mistake_review_events.includes(:operator_user).where(id: evidence_id).to_a
          else
            student.mistake_review_events.includes(:operator_user).recent_first.limit(150).to_a
          end

        events_by_id = filtered_events.index_by(&:id)
        mistakes_by_id = {}

        if evidence_id.nil? && insight_key.blank?
          return assemble_graph(
            snapshots_by_id: {},
            filtered_observations: [],
            filtered_snapshots: [],
            mistakes_by_id: mistakes_by_id,
            events_by_id: events_by_id,
            all_feedbacks: [],
            filtered_events: sort_events(filtered_events)
          )
        end

        snapshots = student.student_knowledge_snapshots.weakest_first.to_a
        snapshots_by_id = snapshots.index_by(&:id)
        base_snapshots = snapshot_id.present? ? snapshots.select { |s| s.id == snapshot_id } : snapshots
        filtered_snapshots =
          if evidence_id.present?
            base_snapshots.select { |s| Array(s.evidence_event_ids).map(&:to_i).include?(evidence_id) }
          else
            []
          end

        feedbacks = student.student_profile_feedbacks.includes(:submitted_by_user).recent_first.limit(30).to_a
        observations = decorate_observations(profile: profile, feedbacks: feedbacks)
        filtered_observations =
          if insight_key.present?
            observations.select { |o| o[:key] == insight_key }
          elsif evidence_id.present?
            matched_snap_ids = filtered_snapshots.map(&:id)
            observations.select do |o|
              o[:evidence_event_ids].include?(evidence_id) || (o[:evidence_snapshot_ids] & matched_snap_ids).any?
            end
          else
            []
          end

        backfill_referenced_l1!(
          student: student,
          snapshots: snapshots_needed_for_trace(snapshots_by_id, filtered_snapshots, filtered_observations),
          observations: filtered_observations,
          mistakes_by_id: mistakes_by_id,
          events_by_id: events_by_id
        )

        assemble_graph(
          snapshots_by_id: snapshots_by_id,
          filtered_observations: filtered_observations,
          filtered_snapshots: filtered_snapshots,
          mistakes_by_id: mistakes_by_id,
          events_by_id: events_by_id,
          all_feedbacks: feedbacks,
          filtered_events: sort_events(filtered_events)
        )
      end

      def execute_mistake_record_filter(student:, profile:, evidence_id:, snapshot_id:, insight_key:)
        filtered_mistakes =
          if evidence_id.present?
            student.mistake_records.where(id: evidence_id).to_a
          else
            student.mistake_records.recent_first.limit(100).to_a
          end

        mistakes_by_id = filtered_mistakes.index_by(&:id)
        events_by_id = {}

        if evidence_id.nil? && insight_key.blank?
          return assemble_graph(
            snapshots_by_id: {},
            filtered_observations: [],
            filtered_snapshots: [],
            mistakes_by_id: mistakes_by_id,
            events_by_id: events_by_id,
            all_feedbacks: [],
            filtered_mistakes: sort_mistakes(filtered_mistakes)
          )
        end

        snapshots = student.student_knowledge_snapshots.weakest_first.to_a
        snapshots_by_id = snapshots.index_by(&:id)
        base_snapshots = snapshot_id.present? ? snapshots.select { |s| s.id == snapshot_id } : snapshots
        filtered_snapshots =
          if evidence_id.present?
            base_snapshots.select { |s| Array(s.evidence_mistake_ids).map(&:to_i).include?(evidence_id) }
          else
            []
          end

        feedbacks = student.student_profile_feedbacks.includes(:submitted_by_user).recent_first.limit(30).to_a
        observations = decorate_observations(profile: profile, feedbacks: feedbacks)
        filtered_observations =
          if insight_key.present?
            observations.select { |o| o[:key] == insight_key }
          elsif evidence_id.present?
            matched_snap_ids = filtered_snapshots.map(&:id)
            observations.select do |o|
              o[:evidence_mistake_ids].include?(evidence_id) || (o[:evidence_snapshot_ids] & matched_snap_ids).any?
            end
          else
            []
          end

        backfill_referenced_l1!(
          student: student,
          snapshots: snapshots_needed_for_trace(snapshots_by_id, filtered_snapshots, filtered_observations),
          observations: filtered_observations,
          mistakes_by_id: mistakes_by_id,
          events_by_id: events_by_id
        )

        assemble_graph(
          snapshots_by_id: snapshots_by_id,
          filtered_observations: filtered_observations,
          filtered_snapshots: filtered_snapshots,
          mistakes_by_id: mistakes_by_id,
          events_by_id: events_by_id,
          all_feedbacks: feedbacks,
          filtered_mistakes: sort_mistakes(filtered_mistakes)
        )
      end

      def execute_profile_feedback_filter(student:, profile:, evidence_id:, insight_key:)
        all_feedbacks = student.student_profile_feedbacks.includes(:submitted_by_user).recent_first.limit(30).to_a
        if evidence_id.present? && all_feedbacks.none? { |fb| fb.id == evidence_id }
          extra = student.student_profile_feedbacks.includes(:submitted_by_user).find_by(id: evidence_id)
          all_feedbacks << extra if extra.present?
        end

        filtered_feedbacks = evidence_id.present? ? all_feedbacks.select { |fb| fb.id == evidence_id } : all_feedbacks

        if evidence_id.nil? && insight_key.blank?
          return assemble_graph(
            snapshots_by_id: {},
            filtered_observations: [],
            filtered_snapshots: [],
            mistakes_by_id: {},
            events_by_id: {},
            all_feedbacks: all_feedbacks,
            filtered_feedbacks: filtered_feedbacks
          )
        end

        observations = decorate_observations(profile: profile, feedbacks: all_feedbacks)
        filtered_observations =
          if insight_key.present?
            observations.select { |o| o[:key] == insight_key }
          elsif evidence_id.present?
            matched_keys = filtered_feedbacks.map(&:insight_key)
            observations.select do |o|
              matched_keys.include?(o[:key]) || o[:evidence_feedback_ids].include?(evidence_id)
            end
          else
            []
          end

        load_observation_trace_and_assemble(
          student: student,
          filtered_observations: filtered_observations,
          all_feedbacks: all_feedbacks,
          filtered_feedbacks: filtered_feedbacks
        )
      end

      # Executes targeted SQL against ONLY the requested L1 table (daily_report,
      # attendance_record, or student_homework_task), skipping the other 5–6 tables.
      def execute_single_l1_table_filter(student:, profile:, evidence_type:, evidence_id:, insight_key:)
        daily_reports = []
        attendance_records = []
        homework_tasks = []

        case evidence_type
        when "daily_report"
          daily_reports =
            if evidence_id.present?
              student.daily_reports.where(id: evidence_id).to_a
            else
              student.daily_reports.order(report_date: :desc, id: :desc).limit(30).to_a
            end
        when "attendance_record"
          attendance_records =
            if evidence_id.present?
              student.attendance_records.where(id: evidence_id).to_a
            else
              student.attendance_records.order(attendance_date: :desc, id: :desc).limit(30).to_a
            end
        when "student_homework_task"
          homework_tasks =
            if evidence_id.present?
              student.student_homework_tasks.where(id: evidence_id).to_a
            else
              student.student_homework_tasks.order(homework_date: :desc, id: :desc).limit(50).to_a
            end
        end

        if insight_key.blank?
          return assemble_graph(
            snapshots_by_id: {},
            filtered_observations: [],
            filtered_snapshots: [],
            mistakes_by_id: {},
            events_by_id: {},
            all_feedbacks: [],
            filtered_daily_reports: daily_reports,
            filtered_attendance_records: attendance_records,
            filtered_homework_tasks: homework_tasks
          )
        end

        all_feedbacks = student.student_profile_feedbacks.includes(:submitted_by_user).recent_first.limit(30).to_a
        filtered_observations = decorate_observations(profile: profile, feedbacks: all_feedbacks)
          .select { |o| o[:key] == insight_key }

        load_observation_trace_and_assemble(
          student: student,
          filtered_observations: filtered_observations,
          all_feedbacks: all_feedbacks,
          filtered_daily_reports: daily_reports,
          filtered_attendance_records: attendance_records,
          filtered_homework_tasks: homework_tasks
        )
      end

      def load_observation_trace_and_assemble(
        student:,
        filtered_observations:,
        all_feedbacks:,
        filtered_feedbacks: [],
        filtered_daily_reports: [],
        filtered_attendance_records: [],
        filtered_homework_tasks: []
      )
        needed_snap_ids = filtered_observations.flat_map { |o| o[:evidence_snapshot_ids] }.uniq
        snapshots_by_id =
          if needed_snap_ids.any?
            student.student_knowledge_snapshots.where(id: needed_snap_ids).index_by(&:id)
          else
            {}
          end

        mistakes_by_id = {}
        events_by_id = {}
        backfill_referenced_l1!(
          student: student,
          snapshots: snapshots_by_id.values,
          observations: filtered_observations,
          mistakes_by_id: mistakes_by_id,
          events_by_id: events_by_id
        )

        assemble_graph(
          snapshots_by_id: snapshots_by_id,
          filtered_observations: filtered_observations,
          filtered_snapshots: [],
          mistakes_by_id: mistakes_by_id,
          events_by_id: events_by_id,
          all_feedbacks: all_feedbacks,
          filtered_feedbacks: filtered_feedbacks,
          filtered_daily_reports: filtered_daily_reports,
          filtered_attendance_records: filtered_attendance_records,
          filtered_homework_tasks: filtered_homework_tasks
        )
      end

      def snapshots_needed_for_trace(snapshots_by_id, filtered_snapshots, filtered_observations)
        obs_snaps = filtered_observations.flat_map { |o| o[:evidence_snapshot_ids].filter_map { |sid| snapshots_by_id[sid] } }
        (filtered_snapshots + obs_snaps).uniq(&:id)
      end

      def backfill_referenced_l1!(student:, snapshots:, observations:, mistakes_by_id:, events_by_id:)
        needed_m_ids = (
          snapshots.flat_map { |s| Array(s.evidence_mistake_ids).map(&:to_i) } +
          observations.flat_map { |o| o[:evidence_mistake_ids] }
        ).uniq - mistakes_by_id.keys
        if needed_m_ids.any?
          student.mistake_records.where(id: needed_m_ids).each { |m| mistakes_by_id[m.id] = m }
        end

        needed_e_ids = (
          snapshots.flat_map { |s| Array(s.evidence_event_ids).map(&:to_i) } +
          observations.flat_map { |o| o[:evidence_event_ids] }
        ).uniq - events_by_id.keys
        if needed_e_ids.any?
          student.mistake_review_events.includes(:operator_user).where(id: needed_e_ids).each { |e| events_by_id[e.id] = e }
        end
      end

      def assemble_graph(
        snapshots_by_id:,
        filtered_observations:,
        filtered_snapshots:,
        mistakes_by_id:,
        events_by_id:,
        all_feedbacks:,
        filtered_mistakes: [],
        filtered_events: [],
        filtered_feedbacks: [],
        filtered_revisions: [],
        filtered_daily_reports: [],
        filtered_attendance_records: [],
        filtered_homework_tasks: []
      )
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
            l2_snapshots: linked_snapshots.map { |s| Memory::Serializers.knowledge_snapshot(s) },
            l1_mistakes: derived_mistake_ids.filter_map { |mid| mistakes_by_id[mid] }.map { |m| Memory::Serializers.audit_mistake(m) },
            l1_review_events: derived_event_ids.filter_map { |eid| events_by_id[eid] }.map { |e| Mistakes::Serializers.review_event(e) },
            l1_feedbacks: linked_feedbacks.map { |fb| Memory::Serializers.feedback(fb) }
          )
        end

        audited_snapshots = filtered_snapshots.map do |snap|
          m_ids = Array(snap.evidence_mistake_ids).map(&:to_i)
          e_ids = Array(snap.evidence_event_ids).map(&:to_i)
          Memory::Serializers.knowledge_snapshot(snap).merge(
            l1_mistakes: m_ids.filter_map { |mid| mistakes_by_id[mid] }.map { |m| Memory::Serializers.audit_mistake(m) },
            l1_review_events: e_ids.filter_map { |eid| events_by_id[eid] }.map { |e| Mistakes::Serializers.review_event(e) }
          )
        end

        {
          observations_trace: observations_trace,
          audited_snapshots: audited_snapshots,
          mistakes: filtered_mistakes,
          events: filtered_events,
          feedbacks: filtered_feedbacks,
          revisions: filtered_revisions,
          daily_reports: filtered_daily_reports,
          attendance_records: filtered_attendance_records,
          student_homework_tasks: filtered_homework_tasks
        }
      end

      def sort_mistakes(records)
        Array(records).sort_by { |m| [ -m.recorded_date.jd, -m.id ] }
      end

      def sort_events(records)
        Array(records).sort_by { |e| [ -e.recorded_at.to_i, -e.id ] }
      end

      def normalize_evidence_type!(raw_type)
        cleaned = raw_type.to_s.strip
        return nil if cleaned.empty?
        return cleaned if SUPPORTED_EVIDENCE_TYPES.include?(cleaned)

        raise DomainError.new(
          code: "invalid_evidence_type",
          message: "不支持的证据类型过滤条件，仅支持：#{SUPPORTED_EVIDENCE_TYPES.join('、')}"
        )
      end

      def parse_optional_positive_id!(raw_id, code:, label:)
        return nil if raw_id.nil? || raw_id.to_s.strip.empty?

        parsed = raw_id.is_a?(Integer) ? raw_id : Integer(raw_id.to_s.strip, 10)
        raise ArgumentError if parsed <= 0

        parsed
      rescue ArgumentError, TypeError
        raise DomainError.new(code: code, message: "#{label}格式无效，请提供正整数标识")
      end
    end
  end
end
