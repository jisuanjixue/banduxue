require "digest/sha1"
require "rexml/document"

# Ports & Adapters gateway encapsulating all official WeChat platform interactions:
# 1) Mini Program login code & phone code exchange (openid / unionid / phone_number)
# 2) UGC text & image content safety moderation (msg_sec_check / img_sec_check)
# 3) Service Account template message push & inbound webhook protocol verification/XML parsing
# 4) Unlimited referral QR code generation
#
# Production routes through LiveAdapter; local development (before official license)
# and automated tests inject FakeAdapter so zero third-party network calls occur.
class WechatGateway
  class Error < StandardError; end
  class AuthError < Error; end
  class ConfigurationError < Error; end

  class << self
    def adapter
      @adapter ||= build_default_adapter
    end

    def adapter=(custom_adapter)
      @adapter = custom_adapter
    end

    def reset_adapter!
      @adapter = build_default_adapter
    end

    def adapter_name
      adapter.adapter_name
    end

    def exchange_login_and_phone(login_code:, phone_code:)
      adapter.exchange_login_and_phone(login_code: login_code, phone_code: phone_code)
    end

    # Exchanges only wx.login() code for openid/unionid (used by ADR-0012 personal-entity pilot).
    def exchange_login_code(login_code:)
      adapter.exchange_login_code(login_code: login_code)
    end

    def check_text_safety(content:, openid:, scene: 2)
      adapter.check_text_safety(content: content, openid: openid, scene: scene)
    end

    def check_image_safety(bytes:, content_type:, filename:, openid:)
      adapter.check_image_safety(
        bytes: bytes,
        content_type: content_type,
        filename: filename,
        openid: openid
      )
    end

    def send_template_message(openid:, template_id:, data:, page: nil)
      adapter.send_template_message(
        openid: openid,
        template_id: template_id,
        data: data,
        page: page
      )
    end

    def generate_unlimited_qrcode(scene:, page:, width: 430)
      adapter.generate_unlimited_qrcode(scene: scene, page: page, width: width)
    end

    def fetch_service_user_unionid(service_openid:)
      adapter.fetch_service_user_unionid(service_openid: service_openid)
    end

    # Verifies WeChat Official Service Account SHA1 server push URL/event signature.
    def valid_service_event_signature?(signature:, timestamp:, nonce:, token: ENV["WECHAT_SERVICE_EVENT_TOKEN"])
      token_str = token.to_s
      sig_str = signature.to_s
      ts_str = timestamp.to_s
      nonce_str = nonce.to_s
      return false if token_str.empty? || sig_str.empty? || ts_str.empty? || nonce_str.empty?

      expected = Digest::SHA1.hexdigest([ token_str, ts_str, nonce_str ].sort.join)
      ActiveSupport::SecurityUtils.secure_compare(expected, sig_str)
    end

    # Parses raw WeChat Official Service Account XML push payload into a normalized event hash.
    # Returns nil for blank, malformed, or non-event XML payloads so callers stay protocol-agnostic.
    def parse_service_event_xml(raw_xml)
      return nil if raw_xml.to_s.strip.empty?

      doc = REXML::Document.new(raw_xml)
      msg_type = doc.elements["xml/MsgType"]&.text.to_s.strip.downcase
      return nil unless msg_type == "event"

      event_name = doc.elements["xml/Event"]&.text.to_s.strip.downcase
      service_openid = doc.elements["xml/FromUserName"]&.text.to_s.strip
      return nil if event_name.empty? || service_openid.empty?

      {
        msg_type: msg_type,
        event: event_name,
        service_openid: service_openid
      }
    rescue REXML::ParseException => e
      Rails.logger.warn("[WechatGateway] malformed service event XML payload: #{e.message}")
      nil
    end

    private

    def build_default_adapter
      mode = Rails.configuration.x.banduxue.wechat_adapter.to_sym
      case mode
      when :live
        LiveAdapter.new
      else
        FakeAdapter.new
      end
    end
  end
end
