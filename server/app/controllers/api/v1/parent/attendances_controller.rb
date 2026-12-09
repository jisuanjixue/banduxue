module Api
  module V1
    module Parent
      # Exposes real-time daily attendance status & chronological timeline
      # for a bound student on the Parent Home tab ("今日学情").
      class AttendancesController < Api::V1::Parent::BaseController
        # GET /api/v1/parent/students/:student_id/attendance
        def show
          student, _binding = find_bound_student_and_binding!(params[:student_id])
          return if performed?

          Student.refresh_expired_statuses!
          student.reload

          date = Attendance::LeaveManager.parse_date!(params[:date], default: Date.current)
          attendance_record = student.attendance_records
            .includes(:arrived_by_user, :departed_by_user)
            .find_by(attendance_date: date)
          leave_requests = student.leave_requests
            .includes(:requested_by_user, :cancelled_by_user)
            .for_date(date)
            .ordered
            .to_a

          render json: Attendance::Serializers.parent_summary(
            student: student,
            date: date,
            attendance_record: attendance_record,
            leave_requests: leave_requests
          ), status: :ok
        rescue Attendance::LeaveManager::DomainError => e
          render_error(code: e.code, message: e.message, status: e.http_status)
        end
      end
    end
  end
end
