module Attendance
  # Shared query building the Parent daily attendance summary & timeline
  # for both read (GET /attendance) and mutation (POST/DELETE /leave_requests) responses.
  class ParentSummaryQuery
    def self.call(student:, date:, today: Date.current)
      attendance_record = student.attendance_records
        .includes(:arrived_by_user, :departed_by_user)
        .find_by(attendance_date: date)
      leave_requests = student.leave_requests
        .includes(:requested_by_user, :cancelled_by_user)
        .for_date(date)
        .ordered
        .to_a

      Attendance::Serializers.parent_summary(
        student: student,
        date: date,
        attendance_record: attendance_record,
        leave_requests: leave_requests,
        today: today
      )
    end
  end
end
