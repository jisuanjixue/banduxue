module Attendance
  # Asynchronous notification job triggered whenever a student's attendance
  # transitions to `arrived` or `departed`. Pushes Service Account template
  # messages via WechatGateway to every bound parent of the student.
  class SendStatusNotificationJob < ApplicationJob
    queue_as :default

    DEFAULT_TEMPLATE_ID = "banduxue_attendance_notice"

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
        WechatGateway.send_template_message(
          openid: parent.wechat_openid.presence || "user_#{parent.id}",
          template_id: template_id,
          data: payload,
          page: page
        )
      end
    end

    private

    def build_template_payload(record:, event_type:)
      case event_type
      when AttendanceRecord::ARRIVED
        operator = record.arrived_by_user&.display_name || "辅导老师"
        remark = record.arrived_is_cross_group ? "由#{operator}跨晚托组协同代管确认" : "伴读学晚托安全守护"
        {
          student_name: record.student.nickname,
          status: "已安全到校",
          time: Attendance::Serializers.format_time_label(record.arrived_at),
          campus: record.campus.name,
          care_group: record.care_group.name,
          operator: operator,
          date: record.attendance_date.iso8601,
          remark: remark
        }
      when AttendanceRecord::DEPARTED
        operator = record.departed_by_user&.display_name || "辅导老师"
        remark = record.departed_is_cross_group ? "由#{operator}跨晚托组协同代管确认" : "伴读学晚托离校签退提醒"
        {
          student_name: record.student.nickname,
          status: "已离校",
          time: Attendance::Serializers.format_time_label(record.departed_at),
          campus: record.campus.name,
          care_group: record.care_group.name,
          operator: operator,
          date: record.attendance_date.iso8601,
          remark: remark
        }
      end
    end
  end
end
