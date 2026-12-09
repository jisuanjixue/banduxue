module Attendance
  # Pure JSON serializer composing Students::Serializer base attributes with
  # Attendance::DailyState domain state so presentation never owns business rules.
  module Serializers
    module_function

    def leave_request(leave)
      return nil if leave.nil?

      {
        id: leave.id,
        student_id: leave.student_id,
        attendance_date: leave.attendance_date.iso8601,
        reason: leave.reason,
        status: leave.status,
        requested_by_user_id: leave.requested_by_user_id,
        requested_by_name: Attendance::DailyState.user_name(leave.requested_by_user, fallback: "家长"),
        cancelled_by_user_id: leave.cancelled_by_user_id,
        cancelled_by_name: Attendance::DailyState.user_name(leave.cancelled_by_user, fallback: "家长"),
        cancelled_at: leave.cancelled_at&.iso8601,
        created_at: leave.created_at.iso8601
      }
    end

    def parent_summary(daily_state)
      student = daily_state.student
      record = daily_state.attendance_record
      student_base = Students::Serializer.call(student, today: daily_state.today)

      {
        student: student_base.slice(
          :id, :full_name, :nickname, :grade, :campus_id, :campus_name,
          :school_class_name, :care_group_id, :care_group_name,
          :lifecycle_status, :lifecycle_label, :care_expires_on
        ),
        attendance_date: daily_state.date.iso8601,
        status: daily_state.status,
        status_label: daily_state.status_label,
        can_submit_leave: daily_state.can_submit_leave?,
        can_cancel_leave: daily_state.can_cancel_leave?,
        leave_request: leave_request(daily_state.active_leave),
        attendance: {
          arrived_at: record&.arrived_at&.iso8601,
          arrived_time_label: Attendance::DailyState.format_time_label(record&.arrived_at),
          arrived_by_user_id: record&.arrived_by_user_id,
          arrived_by_name: Attendance::DailyState.user_name(record&.arrived_by_user, fallback: "辅导老师"),
          arrived_is_cross_group: record&.arrived_is_cross_group || false,
          departed_at: record&.departed_at&.iso8601,
          departed_time_label: Attendance::DailyState.format_time_label(record&.departed_at),
          departed_by_user_id: record&.departed_by_user_id,
          departed_by_name: Attendance::DailyState.user_name(record&.departed_by_user, fallback: "辅导老师"),
          departed_is_cross_group: record&.departed_is_cross_group || false
        },
        timeline: build_timeline(daily_state)
      }
    end

    def build_timeline(daily_state)
      student = daily_state.student
      record = daily_state.attendance_record
      events = []

      daily_state.leave_requests.each do |leave|
        events << {
          id: "leave_submitted_#{leave.id}",
          key: "leave_submitted",
          title: "家长已提交在线请假",
          occurred_at: leave.created_at,
          time_label: Attendance::DailyState.format_time_label(leave.created_at),
          detail: "请假说明：#{leave.reason}",
          actor_name: Attendance::DailyState.user_name(leave.requested_by_user, fallback: "家长"),
          tone: "gray"
        }

        if leave.cancelled? && leave.cancelled_at.present?
          events << {
            id: "leave_cancelled_#{leave.id}",
            key: "leave_cancelled",
            title: "家长已取消请假",
            occurred_at: leave.cancelled_at,
            time_label: Attendance::DailyState.format_time_label(leave.cancelled_at),
            detail: "恢复当日晚托接校安排",
            actor_name: Attendance::DailyState.user_name(leave.cancelled_by_user, fallback: "家长"),
            tone: "amber"
          }
        end
      end

      if record&.arrived_at.present?
        events << build_attendance_event(
          id: "arrived_#{record.id}",
          key: Attendance::DailyState::STATUS_ARRIVED,
          title: "已安全到校",
          action_verb: "已确认安全到校",
          occurred_at: record.arrived_at,
          operator_user: record.arrived_by_user,
          is_cross_group: record.arrived_is_cross_group,
          campus_name: student.campus.name
        )
      end

      if record&.departed_at.present?
        events << build_attendance_event(
          id: "departed_#{record.id}",
          key: Attendance::DailyState::STATUS_DEPARTED,
          title: "已离校签退",
          action_verb: "已确认离校签退",
          occurred_at: record.departed_at,
          operator_user: record.departed_by_user,
          is_cross_group: record.departed_is_cross_group,
          campus_name: student.campus.name
        )
      end

      events.sort_by { |e| [ e[:occurred_at], e[:id] ] }.map do |event|
        event.merge(occurred_at: event[:occurred_at].iso8601)
      end
    end

    def build_attendance_event(id:, key:, title:, action_verb:, occurred_at:, operator_user:, is_cross_group:, campus_name:)
      operator_name = Attendance::DailyState.user_name(operator_user, fallback: "辅导老师") || "辅导老师"
      cover_note = is_cross_group ? "（同校区跨组协同代管）" : ""
      {
        id: id,
        key: key,
        title: title,
        occurred_at: occurred_at,
        time_label: Attendance::DailyState.format_time_label(occurred_at),
        detail: "#{campus_name} · #{operator_name}#{action_verb}#{cover_note}",
        actor_name: operator_name,
        tone: "green"
      }
    end

    def tutor_roster_item(daily_state, daily_report: nil, pinned_next_day_note: nil)
      student = daily_state.student
      record = daily_state.attendance_record
      active_leave = daily_state.active_leave
      student_base = Students::Serializer.call(student, today: daily_state.today)

      student_base.slice(
        :full_name, :nickname, :grade, :campus_id, :campus_name,
        :school_class_id, :school_class_name, :care_group_id, :care_group_name,
        :care_expires_on, :days_until_expiry, :expiring_soon,
        :bound_parent_count, :max_parents, :has_primary_parent
      ).merge(
        student_id: student.id,
        attendance_date: daily_state.date.iso8601,
        status: daily_state.status,
        status_label: daily_state.status_label,
        daily_report_id: daily_report&.id,
        daily_report_status: daily_report&.status,
        daily_report_status_label: DailyReport.status_label_for(daily_report&.status),
        daily_report_read: daily_report&.parent_read? || false,
        daily_report_first_read_by_label: daily_report&.first_read_by_label,
        daily_report_first_read_time_label: Attendance::DailyState.format_time_label(daily_report&.first_read_at),
        daily_report_reaction: daily_report&.parent_reaction,
        daily_report_reacted_by_label: daily_report&.parent_reacted_by_label,
        pinned_next_day_note: pinned_next_day_note,
        leave_request_id: active_leave&.id,
        leave_reason: active_leave&.reason,
        leave_requested_by_name: Attendance::DailyState.user_name(active_leave&.requested_by_user, fallback: "家长"),
        arrived_at: record&.arrived_at&.iso8601,
        arrived_time_label: Attendance::DailyState.format_time_label(record&.arrived_at),
        arrived_by_user_id: record&.arrived_by_user_id,
        arrived_by_name: Attendance::DailyState.user_name(record&.arrived_by_user, fallback: "辅导老师"),
        arrived_is_cross_group: record&.arrived_is_cross_group || false,
        departed_at: record&.departed_at&.iso8601,
        departed_time_label: Attendance::DailyState.format_time_label(record&.departed_at),
        departed_by_user_id: record&.departed_by_user_id,
        departed_by_name: Attendance::DailyState.user_name(record&.departed_by_user, fallback: "辅导老师"),
        departed_is_cross_group: record&.departed_is_cross_group || false,
        operator_user_id: record&.operator_user_id,
        operator_name: Attendance::DailyState.user_name(record&.operator_user, fallback: "辅导老师"),
        share_card: build_share_card(daily_state)
      )
    end

    def build_share_card(daily_state)
      student = daily_state.student
      record = daily_state.attendance_record
      path = "/pages/workspace/index?tab=daily&student_id=#{student.id}&date=#{daily_state.date.iso8601}"

      case daily_state.status
      when Attendance::DailyState::STATUS_DEPARTED
        time_str = Attendance::DailyState.format_time_label(record&.departed_at)
        operator = Attendance::DailyState.user_name(record&.departed_by_user, fallback: "辅导老师") || "辅导老师"
        {
          title: "【安全离校通知】#{student.nickname}已于 #{time_str} 安全离校签退",
          summary: "#{student.campus.name} · 签退确认人：#{operator}",
          path: path
        }
      when Attendance::DailyState::STATUS_ARRIVED
        time_str = Attendance::DailyState.format_time_label(record&.arrived_at)
        operator = Attendance::DailyState.user_name(record&.arrived_by_user, fallback: "辅导老师") || "辅导老师"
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
