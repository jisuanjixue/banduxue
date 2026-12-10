module Api
  module V1
    class AuthController < BaseController
      # POST /api/v1/auth/wechat_phone_login
      def wechat_phone_login
        result = Identity::WechatPhoneLogin.call(
          login_code: params[:login_code],
          phone_code: params[:phone_code],
          referral_code: params[:referral_code].presence || params[:ref].presence,
          scene: params[:scene].presence,
          referrer_parent_id: params[:referrer_parent_id].presence,
          referrer_student_id: params[:referrer_student_id].presence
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
      end
    end
  end
end
