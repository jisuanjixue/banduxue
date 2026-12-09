module Api
  module V1
    class SessionsController < BaseController
      before_action :authenticate_user!

      # GET /api/v1/session
      def show
        render json: serialize_session_payload(
          user: current_user,
          session: current_session
        ), status: :ok
      end

      # PATCH /api/v1/session/active_role
      def update_active_role
        current_session.switch_active_role!(params[:active_role])

        render json: serialize_session_payload(
          user: current_user,
          session: current_session
        ), status: :ok
      end

      # PATCH /api/v1/session/profile
      def update_profile
        display_name = params[:display_name].to_s.strip
        if display_name.empty?
          return render_error(code: "invalid_profile", message: "请填写有效的展示称呼", status: :unprocessable_entity)
        end

        moderate_texts!(display_name, scene: Security::ContentModerationGuard::SCENE_PROFILE)

        current_user.update!(display_name: display_name)

        render json: serialize_session_payload(
          user: current_user,
          session: current_session
        ), status: :ok
      end

      # DELETE /api/v1/session
      def destroy
        current_session.revoke!
        render json: { status: "signed_out" }, status: :ok
      end
    end
  end
end
