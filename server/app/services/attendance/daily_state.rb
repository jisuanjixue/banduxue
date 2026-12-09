module Attendance
  # Deep domain value/query module owning the 4-state daily attendance state machine,
  # leave submission/cancellation eligibility, and display helpers for times & actors.
  # Replaces the shallow ParentSummaryQuery wrapper and pulls domain logic out of Serializers.
  class DailyState
    DISPLAY_TIME_ZONE = "Asia/Shanghai"

    STATUS_PENDING = AttendanceRecord::PENDING
    STATUS_LEAVE = "leave"
    STATUS_ARRIVED = AttendanceRecord::ARRIVED
    STATUS_DEPARTED = AttendanceRecord::DEPARTED

    attr_reader :student, :date, :today, :attendance_record, :leave_requests, :active_leave

    def self.format_time_label(time)
      return nil if time.nil?

      time.in_time_zone(DISPLAY_TIME_ZONE).strftime("%H:%M")
    end

    def self.user_name(user, fallback:)
      return nil if user.nil?

      user.display_name.presence || fallback
    end

    def self.load(student:, date:, today: Date.current)
      attendance_record = student.attendance_records
        .includes(:arrived_by_user, :departed_by_user, :operator_user)
        .find_by(attendance_date: date)
      leave_requests = student.leave_requests
        .includes(:requested_by_user, :cancelled_by_user)
        .for_date(date)
        .ordered
        .to_a

      new(
        student: student,
        date: date,
        today: today,
        attendance_record: attendance_record,
        leave_requests: leave_requests
      )
    end

    def initialize(student:, date:, attendance_record: nil, leave_requests: nil, active_leave: nil, today: Date.current)
      @student = student
      @date = date
      @today = today
      @attendance_record = attendance_record
      @leave_requests = leave_requests ? Array(leave_requests) : Array(active_leave).compact
      @active_leave = active_leave || @leave_requests.find(&:active?)
    end

    def status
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

    def status_label
      case status
      when STATUS_DEPARTED then "已离校"
      when STATUS_ARRIVED then "已安全到校"
      when STATUS_LEAVE then "今日已请假"
      else "待接校"
      end
    end

    def in_care?
      student.in_care_on?(today: today)
    end

    def locked_by_arrival?
      attendance_record&.arrived_or_departed? || false
    end

    def can_submit_leave?
      in_care? && date >= today && !locked_by_arrival?
    end

    def can_cancel_leave?
      in_care? && date >= today && active_leave.present? && !locked_by_arrival?
    end
  end
end
