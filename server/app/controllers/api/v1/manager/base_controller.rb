module Api
  module V1
    module Manager
      # Shared guard and moderation base for all Manager-only organization endpoints.
      class BaseController < Api::V1::BaseController
        before_action :authenticate_user!
        before_action :require_manager_role!

        rescue_from Security::ContentModerationGuard::RejectedError do |e|
          render_error(
            code: "content_safety_rejected",
            message: e.message,
            status: :unprocessable_entity,
            details: { label: e.label }
          )
        end

        rescue_from ActiveRecord::RecordInvalid do |e|
          render_error(
            code: "validation_failed",
            message: e.record.errors.full_messages.join("；"),
            status: :unprocessable_entity
          )
        end

        rescue_from ActiveRecord::RecordNotFound do
          render_error(
            code: "not_found",
            message: "未找到对应的组织档案记录",
            status: :not_found
          )
        end

        private

        def require_manager_role!
          require_active_role!(User::MANAGER)
        end

        def moderate_texts!(*values)
          combined = values.compact.map { |v| v.to_s.strip }.reject(&:empty?).join(" ")
          return if combined.empty?

          Security::ContentModerationGuard.verify_text!(
            content: combined,
            user: current_user,
            scene: Security::ContentModerationGuard::SCENE_COMMENT
          )
        end
      end
    end
  end
end
