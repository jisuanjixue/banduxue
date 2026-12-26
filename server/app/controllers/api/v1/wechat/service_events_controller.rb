module Api
  module V1
    module Wechat
      # Thin HTTP adapter for WeChat Official Service Account server push webhooks:
      # - GET  /api/v1/wechat/service_events : WeChat SHA1 URL ownership verification (`echostr`)
      # - POST /api/v1/wechat/service_events : Delegates XML parsing & openid sync to
      #   Notifications::WechatNotifier / WechatGateway and acknowledges with HTTP 200 "success".
      class ServiceEventsController < ActionController::API
        before_action :verify_wechat_signature!

        def verify
          render plain: params[:echostr].to_s, status: :ok
        end

        def receive
          Notifications::WechatNotifier.handle_service_event!(request.raw_post)
          render plain: "success", status: :ok
        end

        private

        def verify_wechat_signature!
          return if WechatGateway.valid_service_event_signature?(
            signature: params[:signature],
            timestamp: params[:timestamp],
            nonce: params[:nonce]
          )

          render plain: "invalid signature", status: :unauthorized
        end
      end
    end
  end
end
