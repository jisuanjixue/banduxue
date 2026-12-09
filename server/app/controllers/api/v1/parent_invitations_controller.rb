module Api
  module V1
    # Handles privacy-safe preview (unauthenticated) and authenticated acceptance
    # of primary-parent and family-member binding invitations.
    class ParentInvitationsController < BaseController
      before_action :authenticate_user!, only: [ :accept ]

      # GET /api/v1/parent_invitations/:token
      def show
        preview = Family::BindingManager.preview_invitation(token: params[:token])
        status = preview[:token].present? ? :ok : :not_found
        render json: { invitation: preview }, status: status
      end

      # POST /api/v1/parent_invitations/:token/accept
      def accept
        result = Family::BindingManager.accept_invitation!(
          token: params[:token],
          user: current_user,
          relation_label: params[:relation_label],
          session: current_session
        )

        student = result[:student]
        binding_record = result[:binding]
        current_user.reload
        current_session.reload

        render json: {
          already_bound: result[:already_bound],
          binding: Family::Serializers.family_member(binding_record, current_user_id: current_user.id),
          student: Family::Serializers.parent_student(student, binding_record),
          session: serialize_session_payload(user: current_user, session: current_session)
        }, status: :ok
      rescue Security::ContentModerationGuard::RejectedError => e
        render_error(code: "content_safety_rejected", message: e.message, status: :unprocessable_entity, details: { label: e.label })
      rescue Family::BindingManager::ForbiddenError => e
        render_error(code: e.code, message: e.message, status: :forbidden)
      rescue Family::BindingManager::Error => e
        render_error(code: e.code, message: e.message, status: :unprocessable_entity)
      end
    end
  end
end
