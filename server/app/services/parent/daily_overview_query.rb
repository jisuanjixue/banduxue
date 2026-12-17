module Parent
  # Deep composite read-model module for Parent Tab 1 ("今日学情").
  # Collapses the Mini Program's 2-to-4-request orchestration into one authoritative Rails call:
  # - Verifies bound-parent access
  # - Loads the student's recent sent DailyReports
  # - Automatically resolves expired students landing on today (with no today report) to
  #   their latest historical sent report date so attendance & report render in sync
  # - Records atomic first read receipt when an in-care student's sent report is opened
  class DailyOverviewQuery
    def self.call(access:, student_id:, date: nil, today: Date.current)
      student, binding_record = access.authorize_parent_student_binding!(student_id)
      requested_date = Input::IsoDate.parse!(
        date,
        default: today,
        code: "invalid_attendance_date",
        message: "查询日期格式无效，请使用 YYYY-MM-DD 格式"
      )

      sent_scope = DailyReport.sent
        .with_engagement_associations
        .where(student_id: student.id)
        .recent_first
      recent_reports = sent_scope.limit(30).to_a

      expired_notice = DailyReports::Serializers.expired_readonly_notice(student)
      selected_report = sent_scope.find_by(report_date: requested_date)
      resolved_date = requested_date
      auto_resolved_historical = false

      if selected_report.nil? && expired_notice.present? && recent_reports.any? && requested_date == today
        selected_report = recent_reports.first
        resolved_date = selected_report.report_date
        auto_resolved_historical = true
      end

      if selected_report.present?
        DailyReports::ParentEngagement.record_first_read_if_needed!(
          report: selected_report,
          student: student,
          binding: binding_record,
          actor: access.user
        )
      end

      daily_state = Attendance::DailyState.load(student: student, date: resolved_date, today: today)
      can_edit_note = selected_report.present? && DailyReports::ParentEngagement.can_edit_next_day_note?(
        student: student,
        report: selected_report,
        today: today
      )
      published_guide_count = selected_report ? Mistakes::GuideCardBundle.published_count_for_daily_report(selected_report) : 0

      {
        requested_date: requested_date.iso8601,
        resolved_date: resolved_date.iso8601,
        auto_resolved_historical: auto_resolved_historical,
        attendance_summary: Attendance::Serializers.parent_summary(daily_state),
        readonly_expired_notice: expired_notice,
        report: selected_report ? DailyReports::Serializers.parent_report(
          selected_report,
          can_edit_next_day_note: can_edit_note,
          published_guide_card_count: published_guide_count
        ) : nil,
        recent_reports: recent_reports.map { |r| DailyReports::Serializers.report_summary(r) }
      }
    end
  end
end
