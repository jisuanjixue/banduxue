module Attendance
  # Deep domain value/query module owning the 4-state daily attendance state machine,
  # leave submission/cancellation eligibility, zero-N+1 batch loading, and summary counts.
  class DailyState
    STATUS_PENDING = AttendanceRecord::PENDING
    STATUS_LEAVE = "leave"
    STATUS_ARRIVED = AttendanceRecord::ARRIVED
    STATUS_DEPARTED = AttendanceRecord::DEPARTED

    attr_reader :student, :date, :today, :attendance_record, :leave_requests, :active_leave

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

    # Lightweight single-student snapshot without actor/history preloads for internal
    # workflows (e.g. DailyReports::Publishing) that only need status and timestamps.
    def self.load_snapshot(student:, date:, today: Date.current)
      attendance_record = AttendanceRecord.find_by(student_id: student.id, attendance_date: date)
      active_leave = LeaveRequest.active.find_by(student_id: student.id, attendance_date: date)

      new(
        student: student,
        date: date,
        today: today,
        attendance_record: attendance_record,
        active_leave: active_leave
      )
    end

    # Zero-N+1 batch loader returning a Hash[student_id => Attendance::DailyState].
    def self.load_batch(students:, date:, today: Date.current, include_leave_actors: false)
      student_list = Array(students)
      return {} if student_list.empty?

      student_ids = student_list.map(&:id)
      records_by_student = AttendanceRecord
        .includes(:arrived_by_user, :departed_by_user, :operator_user)
        .where(student_id: student_ids, attendance_date: date)
        .index_by(&:student_id)

      leaves_scope = LeaveRequest.active.where(student_id: student_ids, attendance_date: date)
      leaves_scope = leaves_scope.includes(:requested_by_user) if include_leave_actors
      leaves_by_student = leaves_scope.index_by(&:student_id)

      student_list.each_with_object({}) do |student, map|
        map[student.id] = new(
          student: student,
          date: date,
          today: today,
          attendance_record: records_by_student[student.id],
          active_leave: leaves_by_student[student.id]
        )
      end
    end

    # Canonical 4-state attendance tally shared by Tutor roster and Manager supervision views.
    def self.summarize(states)
      list = Array(states)
      {
        total_in_care: list.size,
        pending_count: list.count { |s| s.status == STATUS_PENDING },
        leave_count: list.count { |s| s.status == STATUS_LEAVE },
        arrived_count: list.count { |s| s.status == STATUS_ARRIVED },
        departed_count: list.count { |s| s.status == STATUS_DEPARTED }
      }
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
