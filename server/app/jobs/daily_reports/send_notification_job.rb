module DailyReports
  # Asynchronous Service Account template notification job triggered EXCLUSIVELY after
  # a Tutor or Manager explicitly confirms and sends a DailyReport.
  class SendNotificationJob < ApplicationJob
    queue_as :default

    DEFAULT_TEMPLATE_ID = "banduxue_daily_report_notice"

    def perform(daily_report_id:)
      report = DailyReport.includes(:campus, :care_group, :sent_by_user, student: :bound_parents)
        .find_by(id: daily_report_id)
      return if report.nil? || !report.sent?

      student = report.student
      sender_name = Display::Formatting.user_name(report.sent_by_user, fallback: "辅导老师") || "辅导老师"

      data = {
        student_name: student.nickname,
        date: report.report_date.iso8601,
        campus: report.campus.name,
        sender: sender_name,
        highlight: report.ai_highlight.to_s.slice(0, 40),
        remark: "点击查看今日高清作业照与完整学情总结"
      }

      page = Notifications::ParentNotifier.workspace_path(
        tab: "daily",
        student_id: student.id,
        date: report.report_date
      )
      Notifications::ParentNotifier.deliver_template!(
        student: student,
        template_env_key: "WECHAT_TEMPLATE_DAILY_REPORT",
        default_template_id: DEFAULT_TEMPLATE_ID,
        data: data,
        page: page,
        context_label: "daily_report_id=#{report.id}"
      )
    end
  end
end
