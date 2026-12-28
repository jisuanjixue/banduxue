module Api
  module V1
    class AuthController < BaseController
      # POST /api/v1/auth/wechat_phone_login
      def wechat_phone_login
        result = Identity::WechatPhoneLogin.call(
          login_code: params[:login_code],
          phone_code: params[:phone_code],
          referral: Acquisition::LeadAttribution.from_params(params),
          skip_guest_lead: params[:skip_guest_lead]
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

      # POST /api/v1/auth/pilot_openid_login (ADR-0012 personal-entity pilot)
      def pilot_openid_login
        result = Identity::PilotOpenidLogin.call(
          login_code: params[:login_code],
          phone_number: params[:phone_number],
          passcode: params[:passcode],
          invitation_token: params[:invitation_token],
          referral: Acquisition::LeadAttribution.from_params(params),
          skip_guest_lead: params[:skip_guest_lead]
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
