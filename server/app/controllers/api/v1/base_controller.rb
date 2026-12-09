module Api
  module V1
    class BaseController < ActionController::API
      include ActiveStorage::SetCurrent

      attr_reader :current_session, :current_user

      rescue_from DomainError do |error|
        render_error(
          code: error.code,
          message: error.message,
          status: error.http_status,
          details: error.details
        )
      end

      rescue_from ActiveRecord::RecordInvalid do |error|
        render_error(
          code: "validation_failed",
          message: error.record.errors.full_messages.join("；"),
          status: :unprocessable_entity
        )
      end

      rescue_from ActiveRecord::RecordNotFound do
        render_error(
          code: "not_found",
          message: "未找到对应的记录",
          status: :not_found
        )
      end

      private

      def authenticate_user!
        token = extract_bearer_token
        @current_session = UserSession.authenticate(token)
        @current_user = @current_session&.user

        return if @current_session.present?

        render_error(
          code: "unauthenticated",
          message: "登录状态已失效，请先使用微信手机号登录",
          status: :unauthorized
        )
      end

      def current_active_role
        return nil unless @current_session && @current_user

        # Re-verify the session's active_role is still among the user's currently active roles
        # so role revocations take effect immediately on the next request.
        role = @current_session.active_role
        @current_user.holds_role?(role) ? role : @current_user.resolved_active_role
      end

      def current_access
        @current_access ||= Access::Scope.new(user: current_user, active_role: current_active_role)
      end

      def moderate_texts!(*values, scene: Security::ContentModerationGuard::SCENE_COMMENT)
        Security::ContentModerationGuard.verify_texts!(
          values: values,
          user: current_user,
          scene: scene
        )
      end

      def require_active_role!(*allowed_roles)
        allowed = allowed_roles.map(&:to_s)
        role = current_active_role

        return if role.present? && allowed.include?(role)

        if role == User::GUEST
          render_error(
            code: "guest_access_denied",
            message: "当前为访客视角，暂无权访问校区内部业务接口",
            status: :forbidden
          )
        else
          render_error(
            code: "forbidden_role",
            message: "当前视角无权执行该操作，请切换至具备权限的角色视角",
            status: :forbidden
          )
        end
      end

      def extract_bearer_token
        header = request.headers["Authorization"].to_s
        return nil unless header.start_with?("Bearer ")

        header.delete_prefix("Bearer ").strip.presence
      end

      def render_error(code:, message:, status:, details: nil)
        payload = { code: code, message: message }
        payload[:details] = details if details.present?
        render json: payload, status: status
      end

      def serialize_session_payload(user:, session:, token: nil)
        active_role = current_session == session ? current_active_role : session.active_role
        available_roles = user.available_roles
        nav = Identity::WorkspaceNavigation.for_role(active_role)

        payload = {
          expires_at: session.expires_at.iso8601,
          user: {
            id: user.id,
            phone_number: user.phone_number,
            masked_phone: user.masked_phone,
            display_name: user.display_label,
            available_roles: available_roles,
            role_options: Identity::WorkspaceNavigation.role_cards_for(available_roles),
            active_role: active_role,
            active_role_label: nav[:pill_label],
            can_switch_roles: available_roles.size > 1
          },
          workspace_navigation: {
            role: nav[:role],
            header_title: nav[:header_title],
            pill_label: nav[:pill_label],
            default_tab: nav[:default_tab],
            tabs: nav[:tabs]
          }
        }
        payload[:token] = token if token.present?
        payload
      end
    end
  end
end
