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

          date = result[:attendance_date]
          summary = build_parent_summary(student, date)
          status_code = result[:created] ? :created : :ok

          render json: {
            leave_request: Attendance::Serializers.leave_request(result[:leave_request]),
            attendance_summary: summary
          }, status: status_code
        rescue Attendance::LeaveManager::DomainError => e
          render_error(code: e.code, message: e.message, status: e.http_status)
        rescue Security::ContentModerationGuard::RejectedError => e
          render_error(code: "content_moderation_rejected", message: e.message, status: :unprocessable_entity)
        rescue ActiveRecord::RecordInvalid => e
          render_error(code: "validation_failed", message: e.record.errors.full_messages.first, status: :unprocessable_entity)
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

          summary = build_parent_summary(student, leave.attendance_date)
          render json: {
            leave_request: Attendance::Serializers.leave_request(leave),
            attendance_summary: summary
          }, status: :ok
        rescue Attendance::LeaveManager::DomainError => e
          render_error(code: e.code, message: e.message, status: e.http_status)
        end

        private

        def build_parent_summary(student, date)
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
            leave_requests: leave_requests
          )
        end
      end
    end
  end
end
