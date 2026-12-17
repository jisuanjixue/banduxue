module DailyReports
  # Deep domain module owning the complete post-send DailyReport parent & Next-Day Note lifecycle:
  # - Bound-parent sent report reading (including read-only historical archive for expired students)
  # - Atomic idempotent first read receipt (first_read_at)
  # - Preset warm quick reactions
  # - Next-Day Note submission (latest sent report only, WeChat moderated, re-pins on edit)
  # - Batch/single next-care-day pinned Next-Day Note lookup & atomic Tutor/Manager acknowledgement
  class ParentEngagement
    class << self
      def parent_index(access:, student_id:, date: nil)
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        target_date = date.present? ? Input::IsoDate.parse!(date, message: "日报日期格式无效，请使用 YYYY-MM-DD 格式") : nil

        sent_scope = DailyReport.sent
          .with_engagement_associations
          .where(student_id: student.id)
          .recent_first

        selected_report =
          if target_date.present?
            sent_scope.find_by(report_date: target_date)
          else
            sent_scope.first
          end

        if selected_report.present?
          record_first_read_if_needed!(
            report: selected_report,
            student: student,
            binding: binding_record,
            actor: access.user
          )
        end

        recent_reports = sent_scope.limit(30).to_a

        {
          student: DailyReports::Serializers.student_brief(student),
          requested_date: target_date&.iso8601,
          readonly_expired_notice: DailyReports::Serializers.expired_readonly_notice(student),
          report: selected_report ? serialize_parent_report(
            selected_report,
            can_edit_next_day_note: can_edit_next_day_note?(student: student, report: selected_report)
          ) : nil,
          recent_reports: recent_reports.map { |r| DailyReports::Serializers.report_summary(r) }
        }
      end

      def parent_show(access:, student_id:, report_id:)
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        report = find_parent_sent_report!(student: student, report_id: report_id)

        record_first_read_if_needed!(
          report: report,
          student: student,
          binding: binding_record,
          actor: access.user
        )

        {
          student: DailyReports::Serializers.student_brief(student),
          readonly_expired_notice: DailyReports::Serializers.expired_readonly_notice(student),
          report: serialize_parent_report(
            report,
            can_edit_next_day_note: can_edit_next_day_note?(student: student, report: report)
          )
        }
      end

      def react_as_parent!(access:, actor:, student_id:, report_id:, reaction:)
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        access.ensure_student_in_care!(student, message: "该学员当前未处于在托状态，历史每日学情日报仅支持只读浏览")
        report = find_parent_sent_report!(student: student, report_id: report_id)

        cleaned = reaction.to_s.strip
        unless DailyReport::PARENT_REACTIONS.include?(cleaned)
          raise DomainError.new(
            code: "invalid_reaction",
            message: "请选择有效的预设暖心反馈按钮"
          )
        end

        label = format_parent_label(student: student, binding: binding_record, user: actor)
        record_first_read_if_needed!(report: report, student: student, binding: binding_record, actor: actor)

        report.update!(
          parent_reaction: cleaned,
          parent_reacted_at: Time.current,
          parent_reacted_by_user: actor,
          parent_reacted_by_label: label
        )

        reloaded = report.reload
        {
          student: DailyReports::Serializers.student_brief(student),
          readonly_expired_notice: nil,
          report: serialize_parent_report(
            reloaded,
            can_edit_next_day_note: can_edit_next_day_note?(student: student, report: reloaded)
          )
        }
      end

      def save_next_day_note!(access:, actor:, student_id:, report_id:, next_day_note:)
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        access.ensure_student_in_care!(student, message: "该学员当前未处于在托状态，历史每日学情日报仅支持只读浏览")
        report = find_parent_sent_report!(student: student, report_id: report_id)

        unless latest_sent_report?(student: student, report: report)
          raise DomainError.new(
            code: "report_not_latest",
            message: "仅可在最新一期已发送日报中提交或修改明日叮嘱，以确保次日准确置顶"
          )
        end

        cleaned = next_day_note.to_s.strip
        if cleaned.length < 2 || cleaned.length > DailyReport::MAX_NEXT_DAY_NOTE_LENGTH
          raise DomainError.new(
            code: "invalid_next_day_note",
            message: "明日叮嘱需填写 2 至 #{DailyReport::MAX_NEXT_DAY_NOTE_LENGTH} 个字"
          )
        end

        Security::ContentModerationGuard.verify_text!(content: cleaned, user: actor)

        label = format_parent_label(student: student, binding: binding_record, user: actor)
        record_first_read_if_needed!(report: report, student: student, binding: binding_record, actor: actor)

        attrs = {
          next_day_note: cleaned,
          next_day_note_submitted_at: Time.current,
          next_day_note_by_user: actor,
          next_day_note_by_label: label
        }
        # If the parent updates an already-acknowledged note with new text, re-pin for tutor acknowledgement.
        if cleaned != report.next_day_note.to_s
          attrs[:next_day_note_acknowledged_at] = nil
          attrs[:next_day_note_acknowledged_by_user] = nil
        end
        report.update!(attrs)

        reloaded = report.reload
        {
          student: DailyReports::Serializers.student_brief(student),
          readonly_expired_notice: nil,
          report: serialize_parent_report(
            reloaded,
            can_edit_next_day_note: true
          )
        }
      end

      def acknowledge_next_day_note!(access:, actor:, report_id:)
        report = DailyReport.includes(:student, :next_day_note_acknowledged_by_user).find(report_id)
        access.authorize_staff_student!(report.student)

        unless report.sent? && report.next_day_note.present?
          raise DomainError.new(
            code: "next_day_note_not_found",
            message: "该日报暂无可确认的明日叮嘱",
            http_status: :not_found
          )
        end

        now = Time.current
        DailyReport
          .where(id: report.id, status: DailyReport::STATUS_SENT, next_day_note_acknowledged_at: nil)
          .where.not(next_day_note: [ nil, "" ])
          .update_all(
            next_day_note_acknowledged_at: now,
            next_day_note_acknowledged_by_user_id: actor.id,
            updated_at: now
          )

        {
          pinned_next_day_note: DailyReports::Serializers.pinned_next_day_note(report.reload)
        }
      end

      # Batch query locating each student's most recent prior sent DailyReport strictly before
      # target_date (automatically bridging weekends and leave days to the next care day).
      # Returns a pinned Next-Day Note only when that latest prior report contains a non-blank note.
      def pinned_notes_for_students(student_ids:, target_date:)
        ids = Array(student_ids).compact.uniq
        return {} if ids.empty?

        latest_prior_reports = DailyReport.sent
          .includes(:next_day_note_acknowledged_by_user)
          .select("DISTINCT ON (student_id) daily_reports.*")
          .where(student_id: ids)
          .where("report_date < ?", target_date)
          .order(Arel.sql("student_id ASC, report_date DESC, id DESC"))
          .to_a

        latest_prior_reports.each_with_object({}) do |report, map|
          next if report.next_day_note.blank?

          map[report.student_id] = DailyReports::Serializers.pinned_next_day_note(report)
        end
      end

      def pinned_note_for_student(student_id:, target_date:)
        pinned_notes_for_students(student_ids: [ student_id ], target_date: target_date)[student_id]
      end

      def can_edit_next_day_note?(student:, report:, today: Date.current)
        student.in_care_on?(today: today) && latest_sent_report?(student: student, report: report)
      end

      def record_first_read_if_needed!(report:, student:, binding:, actor:, today: Date.current)
        return if report.nil? || !report.sent? || report.parent_read?
        return unless student.in_care_on?(today: today)

        now = Time.current
        label = format_parent_label(student: student, binding: binding, user: actor)
        DailyReport.where(id: report.id, status: DailyReport::STATUS_SENT, first_read_at: nil)
          .update_all(
            first_read_at: now,
            first_read_by_user_id: actor.id,
            first_read_by_label: label,
            updated_at: now
          )
        report.reload
      end

      private

      def serialize_parent_report(report, can_edit_next_day_note:)
        published_count = Mistakes::GuideCardBundle.published_count_for_daily_report(report)
        DailyReports::Serializers.parent_report(
          report,
          can_edit_next_day_note: can_edit_next_day_note,
          published_guide_card_count: published_count
        )
      end

      def latest_sent_report?(student:, report:)
        !DailyReport.sent
          .where(student_id: student.id)
          .where("report_date > ?", report.report_date)
          .exists?
      end

      def find_parent_sent_report!(student:, report_id:)
        report = DailyReport.sent
          .with_engagement_associations
          .find_by(id: report_id, student_id: student.id)

        if report.nil?
          raise DomainError.new(
            code: "not_found",
            message: "未找到已发布的每日学情日报",
            http_status: :not_found
          )
        end

        report
      end

      def format_parent_label(student:, binding:, user:)
        relation = binding&.relation_label.to_s.strip
        return "#{student.nickname}#{relation}" if relation.present?

        Display::Formatting.user_name(user, fallback: "家长") || "家长"
      end
    end
  end
end
