module Memory
  # Deep domain module owning the pure-PostgreSQL Three-Tier Learning Memory (L1/L2/L3):
  # - Incremental L2 StudentKnowledgeSnapshot projection (synced atomically on mistake/review mutations)
  # - Dual-zone L3 StudentTutoringProfile read, optimistic-locked manual notes editing, and L1 feedback capture
  # - Full L3 -> L2 -> L1 traceable audit queries
  # - Unified PII-scrubbed prompt context assembly prioritizing Manual Notes over AI observations
  class LearningMemoryService
    SUBJECT_PREFIXES = {
      "语文" => "CN",
      "数学" => "MATH",
      "英语" => "EN"
    }.freeze

    GENERIC_GRADE_SUBJECT_TAG_RE = /\A(?:[1-6]|[一二三四五六])年级(?:语文|数学|英语)\z/
    TOP_WEAK_LIMIT = 3
    MIN_RECURRING_MISTAKES_FOR_WEAK = 2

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
      # Extracts deterministic (subject, knowledge_code, knowledge_label) for a MistakeRecord
      # from its subject and normalized core knowledge tags.
      def extract_knowledge_identity(subject:, knowledge_tags:)
        subj = subject.to_s.strip
        tags = MistakeRecord.sanitize_tags(knowledge_tags)
        specific = tags.reject { |t| GENERIC_GRADE_SUBJECT_TAG_RE.match?(t) }
        label = (specific.first || tags.first || "#{subj}综合巩固").to_s.strip.slice(0, 64)

        prefix = SUBJECT_PREFIXES.fetch(subj, "GEN")
        normalized = label.gsub(/\s+/, "_").downcase
        code = "#{prefix}:#{normalized}".slice(0, 80)

        { subject: subj, knowledge_code: code, knowledge_label: label }
      end

      def knowledge_identity_for(mistake_record)
        extract_knowledge_identity(
          subject: mistake_record.subject,
          knowledge_tags: mistake_record.knowledge_tags
        )
      end

      # Deterministically identifies the student's current Top N recurring weak knowledge points
      # from L2 StudentKnowledgeSnapshot rows (total_mistakes_count >= 2 OR review_fail_count > 0,
      # still unmastered with mastery_score < 100), ranked weakest first.
      def top_weak_knowledge_keys_for(student, limit: TOP_WEAK_LIMIT, as_of: Time.current)
        return [] if student.nil?

        student.student_knowledge_snapshots
          .recent_within(Memory::ProfileSynthesizer::L2_WINDOW_DAYS, as_of: as_of)
          .where("total_mistakes_count >= ? OR review_fail_count > ?", MIN_RECURRING_MISTAKES_FOR_WEAK, 0)
          .where("mastery_score < ?", 100.0)
          .order(mastery_score: :asc, total_mistakes_count: :desc, review_fail_count: :desc, id: :asc)
          .limit(limit)
          .pluck(:subject, :knowledge_code)
      end

      # Returns true when the student has non-empty personalized tutoring profile content
      # (Manual Notes Zone or AI Auto-Synthesized Zone) that makes AI prompts student-specific.
      def personalized_profile_present?(student)
        return false if student.nil?

        profile = StudentTutoringProfile.find_by(student_id: student.id)
        return false if profile.nil?
        return true if profile.manual_notes.to_s.strip.present?

        ai_summary = (profile.ai_summary || {}).deep_stringify_keys
        ai_summary["headline"].to_s.strip.present? ||
          ai_summary["learning_rhythm"].to_s.strip.present? ||
          ai_summary["care_tips"].to_s.strip.present? ||
          Array(ai_summary["observations"]).any? do |obs|
            obs.is_a?(Hash) && (
              (obs["title"] || obs[:title]).to_s.strip.present? ||
              (obs["detail"] || obs[:detail]).to_s.strip.present?
            )
          end
      end

      # Buffers L2 bucket updates across multi-record transactions (extraction/settlement/purge)
      # so each affected (subject, knowledge_code) bucket is rebuilt exactly once after L1 writes.
      def with_coalesced_snapshot_sync(now: Time.current)
        if Thread.current[:banduxue_l2_sync_frame]
          return yield
        end

        frame = {
          buckets_by_student_id: Hash.new { |h, k| h[k] = [] },
          students_by_id: {},
          now: now
        }
        Thread.current[:banduxue_l2_sync_frame] = frame
        result = yield
        flush_coalesced_frame!(frame)
        result
      ensure
        Thread.current[:banduxue_l2_sync_frame] = nil if defined?(frame) && Thread.current[:banduxue_l2_sync_frame].equal?(frame)
      end

      def enqueue_or_sync_snapshot_buckets!(student:, buckets:, now: Time.current)
        list = Array(buckets).compact
        return if student.nil? || list.empty?

        if (frame = Thread.current[:banduxue_l2_sync_frame])
          frame[:buckets_by_student_id][student.id].concat(list)
          frame[:students_by_id][student.id] ||= student
        else
          sync_snapshot_buckets!(student: student, buckets: list, now: now)
        end
      end

      # Incrementally syncs L2 StudentKnowledgeSnapshot bucket(s) impacted by a single MistakeRecord.
      # When subject or knowledge_tags change on update, both previous and current buckets are rebuilt.
      def sync_snapshots_for_mistake!(mistake_record, previous_subject: nil, previous_knowledge_tags: nil, now: Time.current)
        return if mistake_record.nil?

        student = mistake_record.student
        buckets = []

        if previous_subject.present? || previous_knowledge_tags.present?
          prev = extract_knowledge_identity(
            subject: previous_subject.presence || mistake_record.subject,
            knowledge_tags: previous_knowledge_tags || mistake_record.knowledge_tags
          )
          buckets << prev
        end

        buckets << knowledge_identity_for(mistake_record)
        sync_snapshot_buckets!(student: student, buckets: buckets, now: now)
      end

      # Incrementally syncs L2 snapshots for a batch of MistakeRecords belonging to one Student.
      def sync_snapshots_for_mistakes!(student:, mistake_records:, now: Time.current)
        records = Array(mistake_records).compact
        return if student.nil? || records.empty?

        buckets = records.map { |rec| knowledge_identity_for(rec) }
        sync_snapshot_buckets!(student: student, buckets: buckets, now: now)
      end

      # Rebuilds specific `(subject, knowledge_code)` buckets for a Student from authoritative
      # L1 MistakeRecord and MistakeReviewEvent rows, deleting empty buckets if mistakes were moved/purged.
      def sync_snapshot_buckets!(student:, buckets:, now: Time.current)
        return if student.nil?

        unique_buckets = Array(buckets).compact.uniq { |b| [ b[:subject], b[:knowledge_code] ] }
        return if unique_buckets.empty?

        # Restrict SQL to ONLY the affected subjects rather than loading the student's entire history.
        affected_subjects = unique_buckets.map { |b| b[:subject] }.compact.uniq
        scoped_mistakes = student.mistake_records
          .where(subject: affected_subjects)
          .order(recorded_date: :desc, id: :desc)
          .to_a
        grouped_mistakes = scoped_mistakes.group_by do |rec|
          ident = knowledge_identity_for(rec)
          [ ident[:subject], ident[:knowledge_code] ]
        end

        unique_buckets.each do |bucket|
          key = [ bucket[:subject], bucket[:knowledge_code] ]
          bucket_mistakes = grouped_mistakes[key] || []

          if bucket_mistakes.empty?
            StudentKnowledgeSnapshot.where(
              student_id: student.id,
              subject: bucket[:subject],
              knowledge_code: bucket[:knowledge_code]
            ).delete_all
            next
          end

          mistake_ids = bucket_mistakes.map(&:id)
          events = MistakeReviewEvent.where(student_id: student.id, mistake_record_id: mistake_ids)
            .order(recorded_at: :desc, id: :desc)
            .to_a

          pass_count = events.count { |e| e.outcome == MistakeReviewEvent::OUTCOME_PASSED }
          fail_count = events.count { |e| e.outcome == MistakeReviewEvent::OUTCOME_FAILED }
          score = compute_mastery_score(
            mistakes: bucket_mistakes,
            pass_count: pass_count,
            fail_count: fail_count
          )
          event_ids = events.map(&:id)
          resolved_label = bucket[:knowledge_label].presence || knowledge_identity_for(bucket_mistakes.first)[:knowledge_label]

          upsert_snapshot!(
            student: student,
            subject: bucket[:subject],
            knowledge_code: bucket[:knowledge_code],
            knowledge_label: resolved_label,
            total_mistakes_count: bucket_mistakes.size,
            review_pass_count: pass_count,
            review_fail_count: fail_count,
            mastery_score: score,
            evidence_mistake_ids: mistake_ids,
            evidence_event_ids: event_ids,
            last_evaluated_at: now
          )
        end
      end

      # Staff-only dual-zone Tutoring Profile read (Tutor limited to own campus, Manager authorized).
      def show_profile(access:, student_id:, today: Date.current)
        student = access.load_staff_student!(student_id)
        build_profile_response(student: student, today: today)
      end

      # Staff-only Manual Zone update with strict optimistic locking, content moderation,
      # physical write-channel isolation, and append-only revision audit persistence.
      def update_manual_notes!(
        access:,
        actor:,
        student_id:,
        manual_notes:,
        expected_lock_version:,
        change_reason: nil,
        today: Date.current
      )
        # Always enforce the real-time expiry guard against server clock (Date.current).
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: "该学员当前未处于在托状态，学员辅学画像已冻结为历史只读，暂不可修改老师人工固定备注",
          today: Date.current
        )

        parsed_version = parse_lock_version!(expected_lock_version)
        clean_notes = manual_notes.to_s.strip
        clean_reason = change_reason.to_s.strip.presence

        if clean_notes.length > StudentTutoringProfile::MAX_MANUAL_NOTES_LENGTH
          raise DomainError.new(
            code: "manual_notes_too_long",
            message: "老师人工固定备注最多 #{StudentTutoringProfile::MAX_MANUAL_NOTES_LENGTH} 字"
          )
        end
        if clean_reason.present? && clean_reason.length > StudentTutoringProfileRevision::MAX_CHANGE_REASON_LENGTH
          raise DomainError.new(
            code: "change_reason_too_long",
            message: "修订说明最多 #{StudentTutoringProfileRevision::MAX_CHANGE_REASON_LENGTH} 字"
          )
        end

        Security::ContentModerationGuard.verify_texts!(
          values: [ clean_notes, clean_reason ],
          user: actor,
          student: student,
          campus_id: student.campus_id
        )

        now = Time.current
        revision = nil
        ActiveRecord::Base.transaction do
          profile = find_or_create_profile!(student: student)
          profile.lock!
          profile.unfreeze_profile!

          previous_notes = profile.manual_notes.to_s
          version_before = profile.manual_lock_version.to_i

          profile.write_manual_zone!(
            manual_notes: clean_notes,
            expected_lock_version: parsed_version,
            actor: actor,
            now: now
          )

          revision = StudentTutoringProfileRevision.create!(
            campus_id: student.campus_id,
            student_id: student.id,
            student_tutoring_profile: profile,
            editor_user: actor,
            lock_version_before: version_before,
            lock_version_after: profile.manual_lock_version,
            previous_notes: previous_notes,
            new_notes: profile.manual_notes,
            change_reason: clean_reason,
            recorded_at: now
          )
        end

        reloaded_rev = StudentTutoringProfileRevision.includes(:editor_user).find(revision.id)
        build_profile_response(student: student, today: today).merge(
          revision: Memory::Serializers.revision(reloaded_rev)
        )
      end

      # Records an immutable L1 teacher correction fact against an AI observation and
      # immediately surfaces the corrected state on reads without triggering an eager
      # per-feedback AI call (absorbed on the next scheduled Memory::WeeklyProfileRefreshJob).
      def submit_ai_feedback!(
        access:,
        actor:,
        student_id:,
        insight_key:,
        correction_note:,
        feedback_type: StudentProfileFeedback::TYPE_INACCURATE,
        today: Date.current
      )
        # Always enforce the real-time expiry guard against server clock (Date.current).
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: "该学员当前未处于在托状态，暂不可提交 AI 自动观察纠偏反馈",
          today: Date.current
        )

        clean_key = insight_key.to_s.strip
        clean_note = correction_note.to_s.strip
        clean_type = feedback_type.to_s.strip.presence || StudentProfileFeedback::TYPE_INACCURATE

        if clean_key.empty? || clean_key.length > 80
          raise DomainError.new(code: "invalid_insight_key", message: "请指定有效的 AI 观察条目标识")
        end
        if clean_note.empty? || clean_note.length > StudentProfileFeedback::MAX_CORRECTION_NOTE_LENGTH
          raise DomainError.new(
            code: "invalid_correction_note",
            message: "纠偏说明不能为空且不超过 #{StudentProfileFeedback::MAX_CORRECTION_NOTE_LENGTH} 字"
          )
        end
        unless StudentProfileFeedback::FEEDBACK_TYPES.include?(clean_type)
          raise DomainError.new(code: "invalid_feedback_type", message: "纠偏类型不支持")
        end

        Security::ContentModerationGuard.verify_texts!(
          values: [ clean_note ],
          user: actor,
          student: student,
          campus_id: student.campus_id
        )

        now = Time.current
        feedback = nil
        ActiveRecord::Base.transaction do
          profile = find_or_create_profile!(student: student)
          profile.lock!
          profile.unfreeze_profile!

          matched_obs = Array(profile.ai_summary&.dig("observations")).find do |obs|
            obs.is_a?(Hash) && (obs["key"].to_s == clean_key || obs[:key].to_s == clean_key)
          end
          snapshot_text =
            if matched_obs.present?
              [ matched_obs["title"] || matched_obs[:title], matched_obs["detail"] || matched_obs[:detail] ]
                .compact.map(&:to_s).reject(&:empty?).join("：").slice(0, 300)
            else
              ""
            end

          feedback = StudentProfileFeedback.create!(
            campus_id: student.campus_id,
            student_id: student.id,
            student_tutoring_profile: profile,
            submitted_by_user: actor,
            insight_key: clean_key,
            insight_snapshot: snapshot_text,
            feedback_type: clean_type,
            correction_note: clean_note,
            ai_version_at_feedback: profile.ai_version.to_i,
            recorded_at: now
          )
        end

        reloaded_fb = StudentProfileFeedback.includes(:submitted_by_user).find(feedback.id)
        build_profile_response(student: student, today: Date.current).merge(
          feedback: Memory::Serializers.feedback(reloaded_fb)
        )
      end

      # Unified PII-scrubbed prompt context assembler injected into DailyReport, GrowthReport,
      # PracticeSheet, and future Socratic Guide AI prompts.
      # Guarantees that "老师人工固定备注区" ALWAYS appears first with explicit higher priority
      # than "AI 自动综合区", and strips all minor PII (full_name, school_class, parent phones,
      # raw 11-digit mobile numbers, and campus name).
      def prompt_context_for(student, reference_date: Date.current, include_weak_snapshots: true)
        return "" if student.nil?

        profile = StudentTutoringProfile.find_by(student_id: student.id)
        ref_time = reference_date.in_time_zone(Display::Formatting::TIME_ZONE).end_of_day
        weak_snapshots =
          if include_weak_snapshots
            student.student_knowledge_snapshots
              .recent_within(Memory::ProfileSynthesizer::L2_WINDOW_DAYS, as_of: ref_time)
              .weakest_first
              .limit(4)
              .to_a
          else
            []
          end

        manual_text = Privacy::MinorTextScrubber.scrub_for_ai(profile&.manual_notes.to_s, student: student)
        ai_summary = (profile&.ai_summary || {}).deep_stringify_keys
        ai_headline = Privacy::MinorTextScrubber.scrub_for_ai(ai_summary["headline"].to_s, student: student)
        ai_rhythm = Privacy::MinorTextScrubber.scrub_for_ai(ai_summary["learning_rhythm"].to_s, student: student)
        ai_tips = Privacy::MinorTextScrubber.scrub_for_ai(ai_summary["care_tips"].to_s, student: student)
        ai_observations = Array(ai_summary["observations"]).first(3).filter_map do |obs|
          next unless obs.is_a?(Hash)

          title = Privacy::MinorTextScrubber.scrub_for_ai(obs["title"] || obs[:title], student: student)
          detail = Privacy::MinorTextScrubber.scrub_for_ai(obs["detail"] || obs[:detail], student: student)
          next if title.empty? && detail.empty?

          "- #{title}：#{detail}"
        end

        has_ai = ai_headline.present? || ai_rhythm.present? || ai_tips.present? || ai_observations.any?
        return "" if manual_text.empty? && !has_ai && weak_snapshots.empty?

        sections = []
        sections << "以下为校区内部「学员辅学画像」脱敏参考（仅用于校准辅导语气与关注重点，严禁向家长照搬内部原句或内部标签）："

        # Section 1 (FIRST & HIGHEST PRIORITY): Manual Notes Zone
        if manual_text.present?
          sections << "【最高优先级 · 老师人工固定备注区（如与下方 AI 自动观察存在冲突，必须无条件以本区为准）】\n#{manual_text}"
        end

        # Section 2 (SECONDARY): AI Auto-Synthesized Zone
        if has_ai
          ai_lines = []
          ai_lines << "- 综合概览：#{ai_headline}" if ai_headline.present?
          ai_lines << "- 学习节奏：#{ai_rhythm}" if ai_rhythm.present?
          ai_lines << "- 现场引导建议：#{ai_tips}" if ai_tips.present?
          ai_lines.concat(ai_observations)
          sections << "【次级参考 · AI 自动综合区（优先级低于老师人工固定备注区）】\n#{ai_lines.join("\n")}"
        end

        # Section 3: L2 Weak Knowledge Snapshots
        if weak_snapshots.any?
          snap_lines = weak_snapshots.map do |s|
            label = Privacy::MinorTextScrubber.scrub_for_ai(s.knowledge_label, student: student)
            "- #{s.subject}「#{label}」：错题 #{s.total_mistakes_count} 道，复测通过 #{s.review_pass_count} / 再错 #{s.review_fail_count}（掌握度 #{s.mastery_score.to_f.round(1)}%）"
          end
          sections << "【近 28 天 L2 知识点掌握快照】\n#{snap_lines.join("\n")}"
        end

        Privacy::MinorTextScrubber.scrub_for_ai(sections.join("\n\n"), student: student)
      end

      # Finds or atomically creates an empty StudentTutoringProfile shell for a student.
      def find_or_create_profile!(student:)
        existing = StudentTutoringProfile.find_by(student_id: student.id)
        return existing if existing.present?

        ActiveRecord::Base.transaction(requires_new: true) do
          StudentTutoringProfile.create!(
            campus_id: student.campus_id,
            student_id: student.id
          )
        end
      rescue ActiveRecord::RecordNotUnique
        StudentTutoringProfile.find_by!(student_id: student.id)
      end

      # Staff-only L3 -> L2 -> L1 traceable learning memory audit query.
      # Aggregates read-only L1 facts (mistakes, review events, feedbacks, revisions,
      # daily reports, attendance records, and homework tasks) and supports deterministic
      # filtering across all canonical evidence_type values + evidence_id.
      def audit_memory(access:, student_id:, snapshot_id: nil, insight_key: nil, evidence_type: nil, evidence_id: nil, today: Date.current)
        student = access.load_staff_student!(student_id)

        normalized_evidence_type = normalize_evidence_type!(evidence_type)
        parsed_evidence_id = parse_optional_positive_id!(evidence_id, code: "invalid_evidence_id", label: "证据编号")
        parsed_snapshot_id = parse_optional_positive_id!(snapshot_id, code: "invalid_snapshot_id", label: "知识点快照编号")

        profile = StudentTutoringProfile.includes(:manual_updated_by_user).find_by(student_id: student.id)
        snapshots = student.student_knowledge_snapshots.weakest_first.to_a
        revisions = student.student_tutoring_profile_revisions.includes(:editor_user).recent_first.limit(20).to_a
        feedbacks = student.student_profile_feedbacks.includes(:submitted_by_user).recent_first.limit(30).to_a
        daily_reports = student.daily_reports.order(report_date: :desc, id: :desc).limit(30).to_a
        attendance_records = student.attendance_records.order(attendance_date: :desc, id: :desc).limit(30).to_a
        student_homework_tasks = student.student_homework_tasks.order(homework_date: :desc, id: :desc).limit(50).to_a

        mistakes_by_id = student.mistake_records.recent_first.limit(100).index_by(&:id)
        events_by_id = student.mistake_review_events.includes(:operator_user).recent_first.limit(150).index_by(&:id)

        # Ensure any mistake/event referenced by snapshots is loaded even if older than default limit.
        referenced_mistake_ids = snapshots.flat_map { |s| Array(s.evidence_mistake_ids).map(&:to_i) }.uniq - mistakes_by_id.keys
        if referenced_mistake_ids.any?
          student.mistake_records.where(id: referenced_mistake_ids).each { |m| mistakes_by_id[m.id] = m }
        end

        referenced_event_ids = snapshots.flat_map { |s| Array(s.evidence_event_ids).map(&:to_i) }.uniq - events_by_id.keys
        if referenced_event_ids.any?
          student.mistake_review_events.includes(:operator_user).where(id: referenced_event_ids).each { |e| events_by_id[e.id] = e }
        end

        # Ensure an explicitly targeted older L1 evidence row owned by this student is loaded if needed.
        if parsed_evidence_id.present?
          case normalized_evidence_type
          when "mistake_record"
            unless mistakes_by_id.key?(parsed_evidence_id)
              extra = student.mistake_records.find_by(id: parsed_evidence_id)
              mistakes_by_id[extra.id] = extra if extra.present?
            end
          when "mistake_review_event"
            unless events_by_id.key?(parsed_evidence_id)
              extra = student.mistake_review_events.includes(:operator_user).find_by(id: parsed_evidence_id)
              events_by_id[extra.id] = extra if extra.present?
            end
          when "profile_feedback"
            unless feedbacks.any? { |fb| fb.id == parsed_evidence_id }
              extra = student.student_profile_feedbacks.includes(:submitted_by_user).find_by(id: parsed_evidence_id)
              feedbacks << extra if extra.present?
            end
          when "daily_report"
            unless daily_reports.any? { |r| r.id == parsed_evidence_id }
              extra = student.daily_reports.find_by(id: parsed_evidence_id)
              daily_reports << extra if extra.present?
            end
          when "attendance_record"
            unless attendance_records.any? { |a| a.id == parsed_evidence_id }
              extra = student.attendance_records.find_by(id: parsed_evidence_id)
              attendance_records << extra if extra.present?
            end
          when "student_homework_task"
            unless student_homework_tasks.any? { |t| t.id == parsed_evidence_id }
              extra = student.student_homework_tasks.find_by(id: parsed_evidence_id)
              student_homework_tasks << extra if extra.present?
            end
          end
        end

        effective_snapshot_id = parsed_snapshot_id || (normalized_evidence_type == "knowledge_snapshot" ? parsed_evidence_id : nil)

        Memory::Serializers.audit_payload(
          student: student,
          profile: profile,
          snapshots: snapshots,
          mistakes_by_id: mistakes_by_id,
          events_by_id: events_by_id,
          feedbacks: feedbacks,
          revisions: revisions,
          daily_reports: daily_reports,
          attendance_records: attendance_records,
          student_homework_tasks: student_homework_tasks,
          filters: {
            snapshot_id: effective_snapshot_id,
            insight_key: insight_key.to_s.strip.presence,
            evidence_type: normalized_evidence_type,
            evidence_id: parsed_evidence_id
          },
          today: today
        )
      end

      private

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

      def parse_lock_version!(raw_value)
        if raw_value.nil? || raw_value.to_s.strip.empty?
          raise DomainError.new(
            code: "invalid_lock_version",
            message: "修改人工固定备注时必须提供当前版本号（expected_lock_version）"
          )
        end

        parsed = raw_value.is_a?(Integer) ? raw_value : Integer(raw_value.to_s.strip, 10)
        raise ArgumentError if parsed.negative?

        parsed
      rescue ArgumentError, TypeError
        raise DomainError.new(
          code: "invalid_lock_version",
          message: "乐观锁版本号无效，请刷新页面后重试"
        )
      end

      def build_profile_response(student:, today: Date.current)
        profile = StudentTutoringProfile.includes(:manual_updated_by_user).find_by(student_id: student.id)
        snapshots = student.student_knowledge_snapshots.weakest_first.to_a
        revisions = student.student_tutoring_profile_revisions.includes(:editor_user).recent_first.limit(15).to_a
        feedbacks = student.student_profile_feedbacks.includes(:submitted_by_user).recent_first.limit(20).to_a

        Memory::Serializers.tutoring_profile_payload(
          student: student,
          profile: profile,
          snapshots: snapshots,
          revisions: revisions,
          feedbacks: feedbacks,
          today: today
        )
      end

      def flush_coalesced_frame!(frame)
        frame[:buckets_by_student_id].each do |student_id, buckets|
          student = frame[:students_by_id][student_id] || Student.find_by(id: student_id)
          next if student.nil?

          sync_snapshot_buckets!(student: student, buckets: buckets, now: frame[:now])
        end
      end

      def compute_mastery_score(mistakes:, pass_count:, fail_count:)
        return 0.0 if mistakes.empty?

        state_points = mistakes.sum do |m|
          case m.status
          when MistakeRecord::STATUS_MASTERED
            100.0
          when MistakeRecord::STATUS_CORRECTED
            case m.review_stage.to_i
            when MistakeRecord::REVIEW_STAGE_DAY_21 then 82.0
            when MistakeRecord::REVIEW_STAGE_DAY_7 then 65.0
            else 45.0
            end
          else
            15.0
          end
        end

        state_score = state_points / mistakes.size.to_f
        total_reviews = pass_count + fail_count
        combined =
          if total_reviews.positive?
            review_rate = (pass_count.to_f / total_reviews) * 100.0
            (state_score * 0.6) + (review_rate * 0.4)
          else
            state_score
          end

        combined.clamp(0.0, 100.0).round(2)
      end

      def upsert_snapshot!(student:, subject:, knowledge_code:, knowledge_label:, total_mistakes_count:, review_pass_count:, review_fail_count:, mastery_score:, evidence_mistake_ids:, evidence_event_ids:, last_evaluated_at:)
        attrs = {
          campus_id: student.campus_id,
          knowledge_label: knowledge_label,
          total_mistakes_count: total_mistakes_count,
          review_pass_count: review_pass_count,
          review_fail_count: review_fail_count,
          mastery_score: mastery_score,
          evidence_mistake_ids: evidence_mistake_ids,
          evidence_event_ids: evidence_event_ids,
          last_evaluated_at: last_evaluated_at
        }

        begin
          ActiveRecord::Base.transaction(requires_new: true) do
            snapshot = StudentKnowledgeSnapshot.lock.find_by(
              student_id: student.id,
              subject: subject,
              knowledge_code: knowledge_code
            )
            if snapshot.present?
              snapshot.update!(attrs)
            else
              StudentKnowledgeSnapshot.create!(
                attrs.merge(
                  student_id: student.id,
                  subject: subject,
                  knowledge_code: knowledge_code
                )
              )
            end
          end
        rescue ActiveRecord::RecordNotUnique
          snapshot = StudentKnowledgeSnapshot.find_by!(
            student_id: student.id,
            subject: subject,
            knowledge_code: knowledge_code
          )
          snapshot.update!(attrs)
        end
      end
    end
  end
end
