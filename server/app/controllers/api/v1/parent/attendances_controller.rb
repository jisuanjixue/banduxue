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

          date = Input::IsoDate.parse!(
            params[:date],
            default: Date.current,
            code: "invalid_attendance_date"
          )
          render json: Attendance::ParentSummaryQuery.call(student: student, date: date), status: :ok
        end
      end
    end
  end
end
