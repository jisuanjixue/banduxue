module Api
  module V1
    module Parent
      # Exposes real-time daily attendance status & chronological timeline
      # for a bound student on the Parent Home tab ("今日学情").
      class AttendancesController < Api::V1::Parent::BaseController
        # GET /api/v1/parent/students/:student_id/attendance
        def show
          payload = Attendance::Desk.parent_attendance(
            access: current_access,
            student_id: params[:student_id],
            date: params[:date]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
