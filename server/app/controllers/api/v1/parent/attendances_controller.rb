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

          date = Input::IsoDate.parse!(
            params[:date],
            default: Date.current,
            code: "invalid_attendance_date"
          )
          daily_state = Attendance::DailyState.load(student: student, date: date)
          render json: Attendance::Serializers.parent_summary(daily_state), status: :ok
        end
      end
    end
  end
end
