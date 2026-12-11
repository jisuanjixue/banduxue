module GrowthReports
  # Thin Solid Queue adapter delivering confirmed GrowthReport WeChat Service Account notifications
  # to all bound parents via the shared Notifications::WechatNotifier deep module.
  class SendNotificationJob < ApplicationJob
    queue_as :default

    def perform(growth_report_id:)
      report = GrowthReport.includes(student: :bound_parents).find_by(id: growth_report_id)
      return if report.nil? || !report.sent?

      student = report.student
      stats = (report.stats_snapshot || {}).deep_symbolize_keys

      Notifications::WechatNotifier.deliver!(
        to: student,
        template_env_key: "WECHAT_GROWTH_REPORT_TEMPLATE_ID",
        default_template_id: "TMPL_GROWTH_REPORT_SENT",
        data: {
          thing1: { value: "#{student.nickname}#{report.period_label}".slice(0, 20) },
          time2: { value: (report.sent_at || Time.current).in_time_zone("Beijing").strftime("%Y-%m-%d %H:%M") },
          thing3: { value: "攻克错题#{stats[:mastered_mistakes_count].to_i}道 积分+#{stats[:earned_habit_points].to_i}".slice(0, 20) },
          thing4: { value: report.ai_summary.to_s.slice(0, 20) }
        },
        page: Notifications::WechatNotifier.workspace_path(
          tab: "growth",
          student_id: student.id
        ),
        context_label: "growth_report_id=#{report.id}"
      )
    end
  end
end
