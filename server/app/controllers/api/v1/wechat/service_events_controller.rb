require "digest/sha1"
require "rexml/document"

module Api
  module V1
    module Wechat
      # Official Service Account server push webhook:
      # - GET  /api/v1/wechat/service_events : WeChat SHA1 URL ownership verification (`echostr`)
      # - POST /api/v1/wechat/service_events : Syncs `User#wechat_service_openid` on subscribe/SCAN
      #   (matched securely via Open Platform `wechat_unionid`) and clears it on unsubscribe.
      class ServiceEventsController < ActionController::API
        before_action :verify_wechat_signature!

        def verify
          render plain: params[:echostr].to_s, status: :ok
        end

        def receive
          process_xml_event(request.raw_post)
          render plain: "success", status: :ok
        rescue REXML::ParseException => e
          Rails.logger.warn("[Wechat::ServiceEventsController] malformed XML payload: #{e.message}")
          render plain: "success", status: :ok
        end

        private

        def verify_wechat_signature!
          return if valid_signature?

          render plain: "invalid signature", status: :unauthorized
        end

        def valid_signature?
          token = ENV["WECHAT_SERVICE_EVENT_TOKEN"].to_s
          signature = params[:signature].to_s
          timestamp = params[:timestamp].to_s
          nonce = params[:nonce].to_s
          return false if token.empty? || signature.empty? || timestamp.empty? || nonce.empty?

          expected = Digest::SHA1.hexdigest([ token, timestamp, nonce ].sort.join)
          ActiveSupport::SecurityUtils.secure_compare(expected, signature)
        end

        def process_xml_event(raw_xml)
          return if raw_xml.to_s.strip.empty?

          doc = REXML::Document.new(raw_xml)
          msg_type = doc.elements["xml/MsgType"]&.text.to_s.strip.downcase
          return unless msg_type == "event"

          event_name = doc.elements["xml/Event"]&.text.to_s.strip.downcase
          service_openid = doc.elements["xml/FromUserName"]&.text.to_s.strip
          return if service_openid.empty?

          case event_name
          when "subscribe", "scan"
            unionid = WechatGateway.fetch_service_user_unionid(service_openid: service_openid)
            return if unionid.blank?

            user = User.find_by(wechat_unionid: unionid)
            user&.update!(wechat_service_openid: service_openid)
          when "unsubscribe"
            User.where(wechat_service_openid: service_openid).update_all(wechat_service_openid: nil)
          end
        rescue WechatGateway::Error => e
          Rails.logger.warn("[Wechat::ServiceEventsController] unionid lookup failed: #{e.message}")
        end
      end
    end
  end
end
