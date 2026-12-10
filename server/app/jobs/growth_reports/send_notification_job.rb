module GrowthReports
  # Thin Solid Queue adapter delivering confirmed GrowthReport WeChat Service Account notifications
  # to all bound parents via the shared Notifications::ParentNotifier deep module.
  class SendNotificationJob < ApplicationJob
    queue_as :default

    def perform(growth_report_id:)
      report = GrowthReport.includes(student: :bound_parents).find_by(id: growth_report_id)
      return if report.nil? || !report.sent?

      student = report.student
      stats = (report.stats_snapshot || {}).deep_symbolize_keys

      Notifications::ParentNotifier.deliver_template!(
        student: student,
        template_env_key: "WECHAT_GROWTH_REPORT_TEMPLATE_ID",
        default_template_id: "TMPL_GROWTH_REPORT_SENT",
        data: {
          thing1: { value: "#{student.nickname}的#{report.period_label}".slice(0, 20) },
          time2: { value: "#{report.period_start_on.iso8601} 至 #{report.period_end_on.iso8601}" },
          thing3: { value: "攻克错题#{stats[:mastered_mistakes_count].to_i}道 积分+#{stats[:earned_habit_points].to_i}".slice(0, 20) },
          thing4: { value: report.ai_summary.to_s.slice(0, 20) }
        },
        page: Notifications::ParentNotifier.workspace_path(
          tab: "growth",
          student_id: student.id
        ),
        context_label: "growth_report_id=#{report.id}"
      )
    end
  end
end
