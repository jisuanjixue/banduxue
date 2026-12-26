module Api
  module V1
    module Parent
      # Allows bound parents to submit moderated leave requests for in_care
      # students and cancel them before arrival confirmation via Attendance::Desk.
      class LeaveRequestsController < Api::V1::Parent::BaseController
        # POST /api/v1/parent/students/:student_id/leave_requests
        def create
          result = Attendance::Desk.submit_leave!(
            access: current_access,
            student_id: params[:student_id],
            reason: params[:reason],
            attendance_date: params[:attendance_date]
          )
          render json: result[:payload], status: result[:created] ? :created : :ok
        end

        # DELETE /api/v1/parent/students/:student_id/leave_requests/:id
        def destroy
          payload = Attendance::Desk.cancel_leave!(
            access: current_access,
            student_id: params[:student_id],
            leave_request_id: params[:id]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
