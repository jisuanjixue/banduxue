module Attendance
  # Unified JSON serialization for leave requests, attendance timelines,
  # and tutor daily roster cards so status labels and time formatting stay consistent.
  module Serializers
    DISPLAY_TIME_ZONE = "Asia/Shanghai"

    STATUS_PENDING = AttendanceRecord::PENDING
    STATUS_LEAVE = "leave"
    STATUS_ARRIVED = AttendanceRecord::ARRIVED
    STATUS_DEPARTED = AttendanceRecord::DEPARTED

    module_function

    def format_time_label(time)
      return nil if time.nil?

      time.in_time_zone(DISPLAY_TIME_ZONE).strftime("%H:%M")
    end

    def user_name(user, fallback:)
      return nil if user.nil?

      user.display_name.presence || fallback
    end

    def effective_status(attendance_record:, active_leave:)
      if attendance_record&.departed?
        STATUS_DEPARTED
      elsif attendance_record&.arrived?
        STATUS_ARRIVED
      elsif active_leave.present?
        STATUS_LEAVE
      else
        STATUS_PENDING
      end
    end

    def status_label(status)
      case status
      when STATUS_DEPARTED then "已离校"
      when STATUS_ARRIVED then "已安全到校"
      when STATUS_LEAVE then "今日已请假"
      else "待接校"
      end
    end

    def leave_request(leave)
      return nil if leave.nil?

      {
        id: leave.id,
        student_id: leave.student_id,
        attendance_date: leave.attendance_date.iso8601,
        reason: leave.reason,
        status: leave.status,
        requested_by_user_id: leave.requested_by_user_id,
        requested_by_name: user_name(leave.requested_by_user, fallback: "家长"),
        cancelled_by_user_id: leave.cancelled_by_user_id,
        cancelled_by_name: user_name(leave.cancelled_by_user, fallback: "家长"),
        cancelled_at: leave.cancelled_at&.iso8601,
        created_at: leave.created_at.iso8601
      }
    end

    def parent_summary(student:, date:, attendance_record:, leave_requests:, today: Date.current)
      active_leave = leave_requests.find(&:active?)
      status = effective_status(attendance_record: attendance_record, active_leave: active_leave)
      in_care = student.lifecycle_status == Student::IN_CARE
      locked_by_arrival = attendance_record&.arrived_or_departed? || false

      {
        student: {
          id: student.id,
          full_name: student.full_name,
          nickname: student.nickname,
          grade: student.grade,
          campus_id: student.campus_id,
          campus_name: student.campus.name,
          school_class_name: student.school_class.full_name,
          care_group_id: student.care_group_id,
          care_group_name: student.care_group.name,
          lifecycle_status: student.lifecycle_status,
          lifecycle_label: student.lifecycle_label,
          care_expires_on: student.care_expires_on.iso8601
        },
        attendance_date: date.iso8601,
        status: status,
        status_label: status_label(status),
        can_submit_leave: in_care && date >= today && !locked_by_arrival,
        can_cancel_leave: in_care && date >= today && active_leave.present? && !locked_by_arrival,
        leave_request: leave_request(active_leave),
        attendance: {
          arrived_at: attendance_record&.arrived_at&.iso8601,
          arrived_time_label: format_time_label(attendance_record&.arrived_at),
          arrived_by_user_id: attendance_record&.arrived_by_user_id,
          arrived_by_name: user_name(attendance_record&.arrived_by_user, fallback: "辅导老师"),
          arrived_is_cross_group: attendance_record&.arrived_is_cross_group || false,
          departed_at: attendance_record&.departed_at&.iso8601,
          departed_time_label: format_time_label(attendance_record&.departed_at),
          departed_by_user_id: attendance_record&.departed_by_user_id,
          departed_by_name: user_name(attendance_record&.departed_by_user, fallback: "辅导老师"),
          departed_is_cross_group: attendance_record&.departed_is_cross_group || false
        },
        timeline: build_timeline(
          student: student,
          attendance_record: attendance_record,
          leave_requests: leave_requests
        )
      }
    end

    def build_timeline(student:, attendance_record:, leave_requests:)
      events = []

      leave_requests.each do |leave|
        events << {
          id: "leave_submitted_#{leave.id}",
          key: "leave_submitted",
          title: "家长已提交在线请假",
          occurred_at: leave.created_at,
          time_label: format_time_label(leave.created_at),
          detail: "请假说明：#{leave.reason}",
          actor_name: user_name(leave.requested_by_user, fallback: "家长"),
          tone: "gray"
        }

        if leave.cancelled? && leave.cancelled_at.present?
          events << {
            id: "leave_cancelled_#{leave.id}",
            key: "leave_cancelled",
            title: "家长已取消请假",
            occurred_at: leave.cancelled_at,
            time_label: format_time_label(leave.cancelled_at),
            detail: "恢复当日晚托接校安排",
            actor_name: user_name(leave.cancelled_by_user, fallback: "家长"),
            tone: "amber"
          }
        end
      end

      if attendance_record&.arrived_at.present?
        events << build_attendance_event(
          id: "arrived_#{attendance_record.id}",
          key: STATUS_ARRIVED,
          title: "已安全到校",
          action_verb: "已确认安全到校",
          occurred_at: attendance_record.arrived_at,
          operator_user: attendance_record.arrived_by_user,
          is_cross_group: attendance_record.arrived_is_cross_group,
          campus_name: student.campus.name
        )
      end

      if attendance_record&.departed_at.present?
        events << build_attendance_event(
          id: "departed_#{attendance_record.id}",
          key: STATUS_DEPARTED,
          title: "已离校签退",
          action_verb: "已确认离校签退",
          occurred_at: attendance_record.departed_at,
          operator_user: attendance_record.departed_by_user,
          is_cross_group: attendance_record.departed_is_cross_group,
          campus_name: student.campus.name
        )
      end

      events.sort_by { |e| [ e[:occurred_at], e[:id] ] }.map do |event|
        event.merge(occurred_at: event[:occurred_at].iso8601)
      end
    end

    def build_attendance_event(id:, key:, title:, action_verb:, occurred_at:, operator_user:, is_cross_group:, campus_name:)
      operator_name = user_name(operator_user, fallback: "辅导老师") || "辅导老师"
      cover_note = is_cross_group ? "（同校区跨组协同代管）" : ""
      {
        id: id,
        key: key,
        title: title,
        occurred_at: occurred_at,
        time_label: format_time_label(occurred_at),
        detail: "#{campus_name} · #{operator_name}#{action_verb}#{cover_note}",
        actor_name: operator_name,
        tone: "green"
      }
    end

    def tutor_roster_item(student:, date:, attendance_record:, active_leave:, today: Date.current)
      status = effective_status(attendance_record: attendance_record, active_leave: active_leave)
      bindings = student.parent_student_bindings

      {
        student_id: student.id,
        full_name: student.full_name,
        nickname: student.nickname,
        grade: student.grade,
        campus_id: student.campus_id,
        campus_name: student.campus.name,
        school_class_id: student.school_class_id,
        school_class_name: student.school_class.full_name,
        care_group_id: student.care_group_id,
        care_group_name: student.care_group.name,
        care_expires_on: student.care_expires_on.iso8601,
        days_until_expiry: student.days_until_expiry(today: today),
        expiring_soon: student.expiring_soon?(today: today),
        bound_parent_count: bindings.size,
        max_parents: ParentStudentBinding::MAX_PARENTS_PER_STUDENT,
        has_primary_parent: bindings.any?(&:is_primary),
        attendance_date: date.iso8601,
        status: status,
        status_label: status_label(status),
        leave_request_id: active_leave&.id,
        leave_reason: active_leave&.reason,
        leave_requested_by_name: user_name(active_leave&.requested_by_user, fallback: "家长"),
        arrived_at: attendance_record&.arrived_at&.iso8601,
        arrived_time_label: format_time_label(attendance_record&.arrived_at),
        arrived_by_user_id: attendance_record&.arrived_by_user_id,
        arrived_by_name: user_name(attendance_record&.arrived_by_user, fallback: "辅导老师"),
        arrived_is_cross_group: attendance_record&.arrived_is_cross_group || false,
        departed_at: attendance_record&.departed_at&.iso8601,
        departed_time_label: format_time_label(attendance_record&.departed_at),
        departed_by_user_id: attendance_record&.departed_by_user_id,
        departed_by_name: user_name(attendance_record&.departed_by_user, fallback: "辅导老师"),
        departed_is_cross_group: attendance_record&.departed_is_cross_group || false,
        operator_user_id: attendance_record&.operator_user_id,
        operator_name: user_name(attendance_record&.operator_user, fallback: "辅导老师"),
        share_card: build_share_card(
          student: student,
          date: date,
          status: status,
          attendance_record: attendance_record
        )
      }
    end

    def build_share_card(student:, date:, status:, attendance_record:)
      path = "/pages/workspace/index?tab=daily&student_id=#{student.id}&date=#{date.iso8601}"
      case status
      when STATUS_DEPARTED
        time_str = format_time_label(attendance_record&.departed_at)
        operator = user_name(attendance_record&.departed_by_user, fallback: "辅导老师") || "辅导老师"
        {
          title: "【安全离校通知】#{student.nickname}已于 #{time_str} 安全离校签退",
          summary: "#{student.campus.name} · 签退确认人：#{operator}",
          path: path
        }
      when STATUS_ARRIVED
        time_str = format_time_label(attendance_record&.arrived_at)
        operator = user_name(attendance_record&.arrived_by_user, fallback: "辅导老师") || "辅导老师"
        {
          title: "【安全到校通知】#{student.nickname}已于 #{time_str} 安全到达#{student.campus.name}",
          summary: "#{student.care_group.name} · 签到确认人：#{operator}",
          path: path
        }
      else
        {
          title: "【今日晚托动态】点击查看#{student.nickname}今日到离校签到状态",
          summary: "#{student.campus.name} · #{student.care_group.name}",
          path: path
        }
      end
    end
  end
end
