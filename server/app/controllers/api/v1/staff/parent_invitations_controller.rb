module Api
  module V1
    module Staff
      # Allows Managers and same-campus active Tutors to issue short-lived,
      # single-use primary parent binding invitations for in_care or expired students.
      class ParentInvitationsController < Api::V1::BaseController
        before_action :authenticate_user!

        # POST /api/v1/staff/students/:student_id/parent_invitations
        def create
          require_active_role!(User::MANAGER, User::TUTOR)
          return if performed?

          student = Student.includes(:campus, :parent_student_bindings).find_by(id: params[:student_id])
          if student.nil?
            return render_error(code: "not_found", message: "未找到对应的学员档案", status: :not_found)
          end

          invitation = Family::BindingManager.issue_primary_invitation!(
            student: student,
            issuer: current_user,
            issuer_role: current_active_role
          )

          render json: { invitation: Family::Serializers.invitation_issued(invitation) }, status: :created
        rescue Family::BindingManager::ForbiddenError => e
          render_error(code: e.code, message: e.message, status: :forbidden)
        rescue Family::BindingManager::Error => e
          render_error(code: e.code, message: e.message, status: :unprocessable_entity)
        end
      end
    end
  end
end
