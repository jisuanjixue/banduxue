module Api
  module V1
    class AuthController < BaseController
      # POST /api/v1/auth/wechat_phone_login
      def wechat_phone_login
        result = Identity::WechatPhoneLogin.call(
          login_code: params[:login_code],
          phone_code: params[:phone_code]
        )

        render json: serialize_session_payload(
          user: result[:user],
          session: result[:session],
          token: result[:token]
        ), status: :ok
      rescue WechatGateway::AuthError => e
        render_error(code: "wechat_auth_failed", message: e.message, status: :unauthorized)
      rescue WechatGateway::Error => e
        render_error(code: "wechat_gateway_error", message: e.message, status: :bad_gateway)
      rescue ActiveRecord::RecordInvalid => e
        render_error(code: "invalid_account", message: e.record.errors.full_messages.join("；"), status: :unprocessable_entity)
      end
    end
  end
end
