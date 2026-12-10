module Attendance
  # Asynchronous notification job triggered whenever a student's attendance
  # transitions to `arrived` or `departed`. Pushes Service Account template
  # messages via WechatGateway to every bound parent of the student with
  # per-recipient error isolation so one failed recipient never blocks others.
  class SendStatusNotificationJob < ApplicationJob
    queue_as :default

    DEFAULT_TEMPLATE_ID = "banduxue_attendance_notice"

    EVENT_CONFIG = {
      AttendanceRecord::ARRIVED => {
        status_label: "已安全到校",
        default_remark: "伴读学晚托安全守护",
        time_attr: :arrived_at,
        user_attr: :arrived_by_user,
        cross_group_attr: :arrived_is_cross_group
      },
      AttendanceRecord::DEPARTED => {
        status_label: "已离校",
        default_remark: "伴读学晚托离校签退提醒",
        time_attr: :departed_at,
        user_attr: :departed_by_user,
        cross_group_attr: :departed_is_cross_group
      }
    }.freeze

    def perform(attendance_record_id:, event_type:)
      record = AttendanceRecord.includes(
        :arrived_by_user,
        :departed_by_user,
        :campus,
        :care_group,
        student: :bound_parents
      ).find_by(id: attendance_record_id)
      return if record.nil?

      student = record.student
      payload = build_template_payload(record: record, event_type: event_type.to_s)
      return if payload.nil?

      page = Notifications::ParentNotifier.workspace_path(
        tab: "daily",
        student_id: student.id,
        date: record.attendance_date
      )
      Notifications::ParentNotifier.deliver_template!(
        student: student,
        template_env_key: "WECHAT_TEMPLATE_ATTENDANCE",
        default_template_id: DEFAULT_TEMPLATE_ID,
        data: payload,
        page: page,
        context_label: "attendance_record_id=#{record.id}"
      )
    end

    private

    def build_template_payload(record:, event_type:)
      cfg = EVENT_CONFIG[event_type]
      return nil if cfg.nil?

      operator_user = record.public_send(cfg[:user_attr])
      operator_name = Display::Formatting.user_name(operator_user, fallback: "辅导老师") || "辅导老师"
      is_cross_group = record.public_send(cfg[:cross_group_attr])
      remark = is_cross_group ? "由#{operator_name}跨晚托组协同代管确认" : cfg[:default_remark]

      {
        student_name: record.student.nickname,
        status: cfg[:status_label],
        time: Display::Formatting.time_hhmm(record.public_send(cfg[:time_attr])),
        campus: record.campus.name,
        care_group: record.care_group.name,
        operator: operator_name,
        date: record.attendance_date.iso8601,
        remark: remark
      }
    end
  end
end
