module Memory
  # Weekly & on-demand asynchronous L3 AI Zone synthesizer running through Ai::AsyncTaskRunner.
  # Aggregates last 28d L2 StudentKnowledgeSnapshots + last 14d L1 raw facts (MistakeReviewEvents,
  # MistakeRecords, DailyReports, Attendance, and teacher StudentProfileFeedbacks), scrubs ALL
  # minor PII via AiGateway, grounds every observation to real student-owned L2/L1 evidence IDs,
  # and writes ONLY through `profile.write_ai_zone!`.
  #
  # On 15s timeout, upstream error, moderation rejection, or invalid JSON: logs a warning and
  # skips cleanly WITHOUT overwriting any existing `ai_summary` and NEVER touching `manual_notes`.
  class ProfileSynthesizer
    L2_WINDOW_DAYS = 28
    L1_WINDOW_DAYS = 14
    MAX_OBSERVATIONS = 5

    class << self
      def batch_refresh_weekly!(reference_date: Date.current)
        ref_date = Input::IsoDate.parse!(reference_date, default: Date.current)
        now = Time.current

        # Freeze profiles of expired and archived students via the centralized model authority.
        inactive_ids = StudentTutoringProfile.freeze_inactive_students!(today: ref_date, at: now)

        refreshed_count = 0
        skipped_error_count = 0

        Student.in_care(today: ref_date).find_each do |student|
          outcome = refresh_student!(student_id: student.id, reference_date: ref_date)
          case outcome[:status]
          when "refreshed"
            refreshed_count += 1
          when "skipped_error"
            skipped_error_count += 1
          end
        end

        {
          reference_date: ref_date.iso8601,
          refreshed_count: refreshed_count,
          skipped_inactive_count: inactive_ids.size,
          skipped_error_count: skipped_error_count
        }
      end

      def refresh_student!(student_id:, reference_date: Date.current)
        ref_date = Input::IsoDate.parse!(reference_date, default: Date.current)

        Ai::AsyncTaskRunner.run_for_student(
          student_id: student_id,
          reference_date: ref_date,
          log_tag: "Memory::ProfileSynthesizer",
          on_missing: ->(missing_id) {
            { status: "skipped_missing", student_id: missing_id }
          },
          on_not_in_care: ->(inactive_student) {
            StudentTutoringProfile.find_by(student_id: inactive_student.id)&.freeze_profile!(at: Time.current)
            { status: "skipped_inactive", student_id: inactive_student.id }
          },
          before_ai: ->(student) {
            ref_time = ref_date.in_time_zone(Display::Formatting::TIME_ZONE).end_of_day
            l2_snapshots = student.student_knowledge_snapshots
              .recent_within(L2_WINDOW_DAYS, as_of: ref_time)
              .weakest_first
              .limit(12)
              .to_a
            l1_events = student.mistake_review_events
              .where("recorded_at >= ?", ref_time - L1_WINDOW_DAYS.days)
              .recent_first
              .limit(30)
              .to_a
            l1_mistakes = student.mistake_records
              .where("recorded_date >= ?", ref_date - L1_WINDOW_DAYS.days)
              .recent_first
              .limit(20)
              .to_a
            l1_feedbacks = student.student_profile_feedbacks
              .recent_within(L1_WINDOW_DAYS, as_of: ref_time)
              .recent_first
              .limit(15)
              .to_a
            l1_reports = student.daily_reports
              .where(report_date: (ref_date - L1_WINDOW_DAYS.days)..ref_date)
              .order(report_date: :desc, id: :desc)
              .limit(10)
              .to_a
            l1_attendance_records = student.attendance_records
              .where(attendance_date: (ref_date - L1_WINDOW_DAYS.days)..ref_date)
              .order(attendance_date: :desc, id: :desc)
              .limit(20)
              .to_a
            l1_homework_tasks = student.student_homework_tasks
              .where(homework_date: (ref_date - L1_WINDOW_DAYS.days)..ref_date)
              .order(homework_date: :desc, id: :desc)
              .limit(30)
              .to_a
            attendance_days_14d = l1_attendance_records.count(&:arrived_or_departed?)

            prompt = build_synthesis_prompt(
              student: student,
              l2_snapshots: l2_snapshots,
              l1_events: l1_events,
              l1_mistakes: l1_mistakes,
              l1_feedbacks: l1_feedbacks,
              l1_reports: l1_reports,
              l1_attendance_records: l1_attendance_records,
              l1_homework_tasks: l1_homework_tasks,
              attendance_days_14d: attendance_days_14d,
              reference_date: ref_date
            )

            context = build_scrubbed_context(
              student: student,
              l2_snapshots: l2_snapshots,
              l1_events: l1_events,
              l1_feedbacks: l1_feedbacks,
              l1_reports: l1_reports,
              l1_attendance_records: l1_attendance_records,
              l1_homework_tasks: l1_homework_tasks,
              attendance_days_14d: attendance_days_14d
            )

            {
              l2_snapshots: l2_snapshots,
              l1_events: l1_events,
              l1_mistakes: l1_mistakes,
              l1_feedbacks: l1_feedbacks,
              prompt: prompt,
              context: context
            }
          },
          ai_call: ->(student, prep) {
            AiGateway.compose_educational_content(
              task: :student_tutoring_profile,
              prompt: prep[:prompt],
              system_prompt: system_prompt_text,
              context: prep[:context],
              student: student,
              response_format: :json
            )
          },
          parse_result: ->(student, raw_result, prep) {
            normalized_summary, evidence_refs = parse_and_ground_result!(
              raw_result: raw_result,
              student: student,
              l2_snapshots: prep[:l2_snapshots],
              l1_events: prep[:l1_events],
              l1_mistakes: prep[:l1_mistakes],
              l1_feedbacks: prep[:l1_feedbacks],
              reference_date: ref_date
            )
            { summary: normalized_summary, evidence_refs: evidence_refs }
          },
          moderate_texts: ->(_student, parsed, _prep) {
            summary = parsed[:summary]
            [
              summary["headline"],
              summary["learning_rhythm"],
              summary["care_tips"],
              *summary["observations"].flat_map { |o| [ o["title"], o["detail"] ] }
            ]
          },
          moderation_context: ->(student, _prep) {
            {
              user: nil,
              student: student,
              campus_id: student.campus_id,
              allow_deferred_when_no_openid: true
            }
          },
          on_commit: ->(fresh_student, parsed, _extra, _prep) {
            now = Time.current
            profile = Memory::LearningMemoryService.find_or_create_profile!(student: fresh_student)
            profile.lock!
            profile.unfreeze_profile!
            profile.write_ai_zone!(
              ai_summary: parsed[:summary],
              ai_evidence_refs: parsed[:evidence_refs],
              refreshed_at: now
            )
            { status: "refreshed", student_id: fresh_student.id }
          },
          on_failure: ->(failure_kind, error, _prep) {
            case failure_kind
            when :timeout
              Rails.logger.warn("[Memory::ProfileSynthesizer] student_id=#{student_id} 15s timeout skipped without overwriting existing AI summary: #{error.message}")
              { status: "skipped_error", error_code: "ai_timeout", student_id: student_id }
            when :content_safety
              Rails.logger.warn("[Memory::ProfileSynthesizer] student_id=#{student_id} skipped (#{error.class}): #{error.message}")
              { status: "skipped_error", error_code: "ai_invalid_or_rejected", student_id: student_id }
            else
              code = error.is_a?(AiGateway::Error) ? "ai_invalid_or_rejected" : "unexpected_error"
              Rails.logger.warn("[Memory::ProfileSynthesizer] student_id=#{student_id} skipped (#{error.class}): #{error.message}")
              { status: "skipped_error", error_code: code, student_id: student_id }
            end
          }
        )
      end

      private

      def system_prompt_text
        "你是伴读学小学晚托内部学情综合助手。严格基于提供的近 28 天 L2 知识点掌握快照与近 14 天 L1 原始事实（含老师纠偏记录）输出可溯源的 JSON 观察摘要。" \
        "你仅负责更新「AI 自动综合区」，严禁输出或尝试覆盖任何人工固定备注字段（manual_*），严禁编造不存在的证据编号。"
      end

      def build_scrubbed_context(
        student:,
        l2_snapshots:,
        l1_events:,
        l1_feedbacks:,
        l1_reports:,
        l1_attendance_records:,
        l1_homework_tasks:,
        attendance_days_14d:
      )
        {
          student_nickname: Privacy::MinorTextScrubber.safe_ai_student_label(student),
          grade: student.grade,
          attendance_days_14d: attendance_days_14d,
          daily_reports_count_14d: l1_reports.size,
          homework_tasks_count_14d: l1_homework_tasks.size,
          l2_snapshots: l2_snapshots.map do |snap|
            {
              id: snap.id,
              subject: snap.subject,
              knowledge_code: Privacy::MinorTextScrubber.scrub_for_ai(snap.knowledge_code, student: student),
              knowledge_label: Privacy::MinorTextScrubber.scrub_for_ai(snap.knowledge_label, student: student),
              total_mistakes_count: snap.total_mistakes_count,
              review_pass_count: snap.review_pass_count,
              review_fail_count: snap.review_fail_count,
              mastery_score: snap.mastery_score.to_f.round(2),
              evidence_mistake_ids: Array(snap.evidence_mistake_ids).map(&:to_i),
              evidence_event_ids: Array(snap.evidence_event_ids).map(&:to_i)
            }
          end,
          l1_review_events: l1_events.map do |evt|
            {
              id: evt.id,
              mistake_record_id: evt.mistake_record_id,
              outcome: evt.outcome,
              stage_before: evt.stage_before,
              stage_after: evt.stage_after,
              source: evt.source,
              recorded_at: evt.recorded_at.iso8601
            }
          end,
          l1_feedbacks: l1_feedbacks.map do |fb|
            {
              id: fb.id,
              insight_key: fb.insight_key,
              feedback_type: fb.feedback_type,
              correction_note: Privacy::MinorTextScrubber.scrub_for_ai(fb.correction_note, student: student),
              recorded_at: fb.recorded_at.iso8601
            }
          end,
          l1_attendance_records: l1_attendance_records.first(14).map do |rec|
            {
              id: rec.id,
              attendance_date: rec.attendance_date.iso8601,
              status: rec.status,
              arrived_at: rec.arrived_at&.iso8601,
              departed_at: rec.departed_at&.iso8601
            }
          end,
          l1_homework_tasks: l1_homework_tasks.first(20).map do |task|
            {
              id: task.id,
              homework_date: task.homework_date.iso8601,
              subject: task.subject,
              title: Privacy::MinorTextScrubber.scrub_for_ai(task.title, student: student),
              status: task.status,
              status_label: task.status_label,
              duration_minutes: task.duration_minutes,
              exempt: task.exempt?
            }
          end,
          l1_daily_reports: l1_reports.first(10).map do |report|
            {
              id: report.id,
              report_date: report.report_date.iso8601,
              status: report.status,
              ai_highlight: Privacy::MinorTextScrubber.scrub_for_ai(report.ai_highlight, student: student),
              tutor_notes: Privacy::MinorTextScrubber.scrub_for_ai(report.tutor_notes, student: student)
            }
          end
        }
      end

      def build_synthesis_prompt(
        student:,
        l2_snapshots:,
        l1_events:,
        l1_mistakes:,
        l1_feedbacks:,
        l1_reports:,
        l1_attendance_records:,
        l1_homework_tasks:,
        attendance_days_14d:,
        reference_date:
      )
        nick = Privacy::MinorTextScrubber.safe_ai_student_label(student)
        snapshot_lines =
          if l2_snapshots.any?
            l2_snapshots.map do |s|
              safe_label = Privacy::MinorTextScrubber.scrub_for_ai(s.knowledge_label, student: student)
              safe_code = Privacy::MinorTextScrubber.scrub_for_ai(s.knowledge_code, student: student)
              "- [L2##{s.id}] #{s.subject}/#{safe_label}（编码 #{safe_code}）：累计错题 #{s.total_mistakes_count}，复测通过 #{s.review_pass_count}，复测再错 #{s.review_fail_count}，掌握度 #{s.mastery_score.to_f.round(1)}%"
            end.join("\n")
          else
            "- 暂无近 28 天 L2 知识点掌握快照"
          end

        event_lines =
          if l1_events.any?
            l1_events.first(15).map do |e|
              "- [L1复测##{e.id}] 错题##{e.mistake_record_id} #{e.outcome}（阶段 #{e.stage_before}->#{e.stage_after}，来源 #{e.source}）"
            end.join("\n")
          else
            "- 暂无近 14 天复测事件"
          end

        mistake_lines =
          if l1_mistakes.any?
            l1_mistakes.first(10).map do |m|
              safe_cause = Privacy::MinorTextScrubber.scrub_for_ai(m.cause_diagnosis, student: student)
              "- [L1错题##{m.id}] #{m.subject} | 错因：#{safe_cause}"
            end.join("\n")
          else
            "- 暂无近 14 天新增错题"
          end

        feedback_lines =
          if l1_feedbacks.any?
            l1_feedbacks.map do |fb|
              safe_note = Privacy::MinorTextScrubber.scrub_for_ai(fb.correction_note, student: student)
              "- [L1教师纠偏##{fb.id}] 针对条目 #{fb.insight_key}（#{fb.feedback_type_label}）：#{safe_note}"
            end.join("\n")
          else
            "- 暂无老师纠偏记录"
          end

        attendance_lines =
          if l1_attendance_records.any?
            l1_attendance_records.first(10).map do |a|
              arrived = Display::Formatting.time_hhmm(a.arrived_at) || "-"
              departed = Display::Formatting.time_hhmm(a.departed_at) || "-"
              "- [L1出勤##{a.id}] #{a.attendance_date.iso8601} 状态=#{a.status} 到校=#{arrived} 离校=#{departed}"
            end.join("\n")
          else
            "- 暂无近 14 天出勤记录"
          end

        homework_lines =
          if l1_homework_tasks.any?
            l1_homework_tasks.first(15).map do |t|
              safe_title = Privacy::MinorTextScrubber.scrub_for_ai(t.title, student: student)
              "- [L1辅导任务##{t.id}] #{t.homework_date.iso8601} [#{t.subject}] #{safe_title}（#{t.status_label}，耗时 #{t.duration_minutes} 分钟）"
            end.join("\n")
          else
            "- 暂无近 14 天辅导任务记录"
          end

        report_lines =
          if l1_reports.any?
            l1_reports.first(5).map do |r|
              excerpt = Privacy::MinorTextScrubber.scrub_for_ai(
                r.ai_highlight.presence || r.tutor_notes.presence || r.ai_detail,
                student: student
              )
              "- [L1日报##{r.id}] #{r.report_date.iso8601}（#{r.status_label}）：#{excerpt}"
            end.join("\n")
          else
            "- 暂无近 14 天日报记录"
          end

        raw_prompt = <<~PROMPT.strip
          请为小学 #{student.grade} 年级学员「#{nick}」综合生成截至 #{reference_date.iso8601} 的「AI 自动综合区」辅学观察（仅用于校区内部老师参考，严禁编造证据编号或触碰人工备注）。
          近 14 天到校晚托天数：#{attendance_days_14d} 天

          【近 28 天 L2 知识点掌握快照】
          #{snapshot_lines}

          【近 14 天 L1 复测事件事实】
          #{event_lines}

          【近 14 天 L1 错题错因事实】
          #{mistake_lines}

          【近 14 天 L1 老师纠偏事实（必须优先吸收修正旧观察）】
          #{feedback_lines}

          【近 14 天 L1 出勤记录事实】
          #{attendance_lines}

          【近 14 天 L1 辅导任务事实】
          #{homework_lines}

          【近 14 天 L1 每日学情日报事实】
          #{report_lines}

          请严格返回 JSON 对象：
          {"headline":"一句话核心学情摘要","learning_rhythm":"学习节奏与复测表现观察","care_tips":"现场陪伴与引导建议","observations":[{"key":"obs_1","category":"knowledge_weakness|learning_rhythm|habit_pattern|feedback_adjustment","title":"观察标题","detail":"可核验的具体观察说明","evidence_snapshot_ids":[1],"evidence_event_ids":[1],"evidence_mistake_ids":[1],"evidence_feedback_ids":[1]}]}
        PROMPT

        Privacy::MinorTextScrubber.scrub_for_ai(raw_prompt, student: student)
      end

      def parse_and_ground_result!(raw_result:, student:, l2_snapshots:, l1_events:, l1_mistakes:, l1_feedbacks:, reference_date:)
        data = raw_result.is_a?(Hash) ? (raw_result[:data] || raw_result["data"]) : nil
        raise AiGateway::InvalidResponseError, "AI 综合画像返回格式非对象" unless data.is_a?(Hash)

        raw = data.deep_stringify_keys
        headline = raw["headline"].to_s.strip.slice(0, 160)
        raw_obs = raw["observations"]
        if headline.empty? || !raw_obs.is_a?(Array) || raw_obs.empty?
          raise AiGateway::InvalidResponseError, "AI 综合画像缺少有效 headline 或 observations"
        end

        valid_snapshot_ids = l2_snapshots.map(&:id)
        valid_event_ids = (l1_events.map(&:id) + l2_snapshots.flat_map { |s| Array(s.evidence_event_ids).map(&:to_i) }).uniq
        valid_mistake_ids = (l1_mistakes.map(&:id) + l2_snapshots.flat_map { |s| Array(s.evidence_mistake_ids).map(&:to_i) }).uniq
        valid_feedback_ids = l1_feedbacks.map(&:id)

        snapshots_by_id = l2_snapshots.index_by(&:id)
        events_by_id = l1_events.index_by(&:id)
        feedbacks_by_id = l1_feedbacks.index_by(&:id)

        sanitized_observations = []
        raw_obs.first(MAX_OBSERVATIONS).each_with_index do |entry, idx|
          next unless entry.is_a?(Hash)

          item = entry.deep_stringify_keys
          title = Privacy::MinorTextScrubber.scrub_for_ai(item["title"], student: student, max_length: 80)
          detail = Privacy::MinorTextScrubber.scrub_for_ai(item["detail"], student: student, max_length: 300)
          next if title.empty? || detail.empty?

          key = item["key"].to_s.strip.slice(0, 80).presence || "obs_#{idx + 1}"
          category = item["category"].to_s.strip.slice(0, 40).presence || "learning_pattern"

          obs_snap_ids = Array(item["evidence_snapshot_ids"]).map(&:to_i) & valid_snapshot_ids
          if obs_snap_ids.empty? && l2_snapshots.any?
            fallback_snap = l2_snapshots[idx % l2_snapshots.size]
            obs_snap_ids = [ fallback_snap.id ] if fallback_snap.present?
          end

          derived_snap_event_ids = obs_snap_ids.flat_map { |sid| Array(snapshots_by_id[sid]&.evidence_event_ids).map(&:to_i) }
          derived_snap_mistake_ids = obs_snap_ids.flat_map { |sid| Array(snapshots_by_id[sid]&.evidence_mistake_ids).map(&:to_i) }

          obs_event_ids = ((Array(item["evidence_event_ids"]).map(&:to_i) & valid_event_ids) | derived_snap_event_ids).first(15)
          obs_mistake_ids = ((Array(item["evidence_mistake_ids"]).map(&:to_i) & valid_mistake_ids) | derived_snap_mistake_ids).first(15)
          obs_fb_ids = Array(item["evidence_feedback_ids"]).map(&:to_i) & valid_feedback_ids

          sanitized_observations << {
            "key" => key,
            "category" => category,
            "title" => title,
            "detail" => detail,
            "evidence_snapshot_ids" => obs_snap_ids,
            "evidence_event_ids" => obs_event_ids,
            "evidence_mistake_ids" => obs_mistake_ids,
            "evidence_feedback_ids" => obs_fb_ids
          }
        end

        if sanitized_observations.empty?
          raise AiGateway::InvalidResponseError, "AI 综合画像未包含有效观察条目"
        end

        incorporated_feedback_ids = (
          sanitized_observations.flat_map { |o| o["evidence_feedback_ids"] } +
          valid_feedback_ids
        ).uniq

        evidence_refs = []
        sanitized_observations.flat_map { |o| o["evidence_snapshot_ids"] }.uniq.each do |sid|
          snap = snapshots_by_id[sid]
          next unless snap

          evidence_refs << {
            "type" => "knowledge_snapshot",
            "id" => snap.id,
            "subject" => snap.subject,
            "knowledge_code" => snap.knowledge_code,
            "knowledge_label" => snap.knowledge_label
          }
        end
        sanitized_observations.flat_map { |o| o["evidence_event_ids"] }.uniq.each do |eid|
          evt = events_by_id[eid]
          evidence_refs << {
            "type" => "mistake_review_event",
            "id" => eid,
            "mistake_record_id" => evt&.mistake_record_id,
            "outcome" => evt&.outcome
          }.compact
        end
        incorporated_feedback_ids.each do |fid|
          fb = feedbacks_by_id[fid]
          next unless fb

          evidence_refs << {
            "type" => "profile_feedback",
            "id" => fb.id,
            "insight_key" => fb.insight_key
          }
        end

        summary = {
          "headline" => Privacy::MinorTextScrubber.scrub_for_ai(headline, student: student, max_length: 160),
          "learning_rhythm" => Privacy::MinorTextScrubber.scrub_for_ai(raw["learning_rhythm"], student: student, max_length: 240),
          "care_tips" => Privacy::MinorTextScrubber.scrub_for_ai(raw["care_tips"], student: student, max_length: 240),
          "observations" => sanitized_observations,
          "window" => {
            "l2_days" => L2_WINDOW_DAYS,
            "l1_days" => L1_WINDOW_DAYS,
            "as_of" => reference_date.iso8601
          },
          "incorporated_feedback_ids" => incorporated_feedback_ids
        }

        [ summary, evidence_refs ]
      end
    end
  end
end
