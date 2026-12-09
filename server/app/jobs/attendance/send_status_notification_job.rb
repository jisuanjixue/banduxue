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
      parents = student.bound_parents.order(:id).to_a
      return if parents.empty?

      payload = build_template_payload(record: record, event_type: event_type.to_s)
      return if payload.nil?

      template_id = ENV.fetch("WECHAT_TEMPLATE_ATTENDANCE", DEFAULT_TEMPLATE_ID)
      page = "pages/workspace/index?tab=daily&student_id=#{student.id}&date=#{record.attendance_date.iso8601}"

      parents.each do |parent|
        openid = parent.wechat_openid.to_s.strip
        next if openid.empty?

        begin
          WechatGateway.send_template_message(
            openid: openid,
            template_id: template_id,
            data: payload,
            page: page
          )
        rescue WechatGateway::Error => e
          Rails.logger.warn(
            "[Attendance::SendStatusNotificationJob] failed to notify parent_id=#{parent.id} " \
            "for attendance_record_id=#{record.id}: #{e.message}"
          )
        end
      end
    end

    private

    def build_template_payload(record:, event_type:)
      cfg = EVENT_CONFIG[event_type]
      return nil if cfg.nil?

      operator_user = record.public_send(cfg[:user_attr])
      operator_name = Attendance::Serializers.user_name(operator_user, fallback: "辅导老师") || "辅导老师"
      is_cross_group = record.public_send(cfg[:cross_group_attr])
      remark = is_cross_group ? "由#{operator_name}跨晚托组协同代管确认" : cfg[:default_remark]

      {
        student_name: record.student.nickname,
        status: cfg[:status_label],
        time: Attendance::Serializers.format_time_label(record.public_send(cfg[:time_attr])),
        campus: record.campus.name,
        care_group: record.care_group.name,
        operator: operator_name,
        date: record.attendance_date.iso8601,
        remark: remark
      }
    end
  end
end
