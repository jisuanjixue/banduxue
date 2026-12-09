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
      parents = student.bound_parents.order(:id).to_a
      return if parents.empty?

      template_id = ENV.fetch("WECHAT_TEMPLATE_DAILY_REPORT", DEFAULT_TEMPLATE_ID)
      page = "pages/workspace/index?tab=daily&student_id=#{student.id}&date=#{report.report_date.iso8601}"
      sender_name = Attendance::DailyState.user_name(report.sent_by_user, fallback: "辅导老师") || "辅导老师"

      data = {
        student_name: student.nickname,
        date: report.report_date.iso8601,
        campus: report.campus.name,
        sender: sender_name,
        highlight: report.ai_highlight.to_s.slice(0, 40),
        remark: "点击查看今日高清作业照与完整学情总结"
      }

      parents.each do |parent|
        openid = parent.wechat_openid.to_s.strip
        next if openid.empty?

        begin
          WechatGateway.send_template_message(
            openid: openid,
            template_id: template_id,
            data: data,
            page: page
          )
        rescue WechatGateway::Error => e
          Rails.logger.warn(
            "[DailyReports::SendNotificationJob] failed for parent_id=#{parent.id} " \
            "daily_report_id=#{report.id}: #{e.message}"
          )
        end
      end
    end
  end
end
