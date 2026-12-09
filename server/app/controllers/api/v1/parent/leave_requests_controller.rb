module Api
  module V1
    module Parent
      # Allows bound parents to submit moderated leave requests for in_care
      # students and cancel them before arrival confirmation.
      class LeaveRequestsController < Api::V1::Parent::BaseController
        # POST /api/v1/parent/students/:student_id/leave_requests
        def create
          student, _binding = find_bound_student_and_binding!(params[:student_id])
          return if performed?

          result = Attendance::LeaveManager.submit!(
            student: student,
            user: current_user,
            reason: params[:reason],
            attendance_date: params[:attendance_date]
          )

          daily_state = Attendance::DailyState.load(student: student, date: result[:attendance_date])
          status_code = result[:created] ? :created : :ok

          render json: {
            leave_request: Attendance::Serializers.leave_request(result[:leave_request]),
            attendance_summary: Attendance::Serializers.parent_summary(daily_state)
          }, status: status_code
        end

        # DELETE /api/v1/parent/students/:student_id/leave_requests/:id
        def destroy
          student, _binding = find_bound_student_and_binding!(params[:student_id])
          return if performed?

          leave = Attendance::LeaveManager.cancel!(
            student: student,
            leave_request_id: params[:id],
            user: current_user
          )

          daily_state = Attendance::DailyState.load(student: student, date: leave.attendance_date)
          render json: {
            leave_request: Attendance::Serializers.leave_request(leave),
            attendance_summary: Attendance::Serializers.parent_summary(daily_state)
          }, status: :ok
        end
      end
    end
  end
end
