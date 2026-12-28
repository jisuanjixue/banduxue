require "digest"

# Deterministic in-memory WechatGateway adapter used in tests and pre-license local development.
class WechatGateway
  class FakeAdapter
    DEFAULT_BLOCKED_TERMS = %w[
      违规 代写 保过 涉黄 赌博 违禁 违法广告 暴力血腥
    ].freeze

    # Minimal valid 1x1 transparent PNG binary for QR code responses.
    MINIMAL_PNG_BYTES = [
      137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82,
      0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196,
      137, 0, 0, 0, 13, 73, 68, 65, 84, 120, 156, 99, 96, 0, 0, 0,
      2, 0, 1, 226, 33, 188, 51, 0, 0, 0, 0, 73, 69, 78, 68, 174,
      66, 96, 130
    ].pack("C*").freeze

    attr_reader :sent_template_messages, :generated_qrcodes, :blocked_terms

    def initialize(blocked_terms: DEFAULT_BLOCKED_TERMS)
      @phone_code_registry = {}
      @service_openid_registry = {}
      @sent_template_messages = []
      @generated_qrcodes = []
      @blocked_terms = blocked_terms.dup
    end

    def adapter_name
      "fake"
    end

    # Register an explicit deterministic mapping for tests.
    def register_phone_code(phone_code:, phone_number:, openid: nil, unionid: nil)
      normalized_phone = phone_number.to_s.strip
      @phone_code_registry[phone_code.to_s] = {
        phone_number: normalized_phone,
        openid: openid || deterministic_id("openid", normalized_phone),
        unionid: unionid || deterministic_id("unionid", normalized_phone)
      }
    end

    def exchange_login_code(login_code:)
      login_str = login_code.to_s.strip
      if login_str.empty? || login_str.start_with?("invalid_")
        raise WechatGateway::AuthError, "微信登录凭证无效，请重新登录"
      end

      {
        openid: deterministic_id("pilot_openid", login_str),
        unionid: deterministic_id("pilot_unionid", login_str)
      }
    end

    def exchange_login_and_phone(login_code:, phone_code:)
      login_str = login_code.to_s.strip
      phone_str = phone_code.to_s.strip

      if login_str.empty? || phone_str.empty? || login_str.start_with?("invalid_") || phone_str.start_with?("invalid_")
        raise WechatGateway::AuthError, "微信登录凭证或手机号授权码无效，请重新授权"
      end

      if @phone_code_registry.key?(phone_str)
        return @phone_code_registry[phone_str].dup
      end

      if phone_str.start_with?("mock_phone:")
        raw_phone = phone_str.delete_prefix("mock_phone:").strip
        if raw_phone.match?(/\A1\d{10}\z/)
          return {
            phone_number: raw_phone,
            openid: deterministic_id("openid", raw_phone),
            unionid: deterministic_id("unionid", raw_phone)
          }
        end
      end

      raise WechatGateway::AuthError, "未能换取有效的微信手机号，请重新授权"
    end

    def check_text_safety(content:, openid:, scene: 2)
      text = content.to_s
      matched_term = @blocked_terms.find { |term| text.include?(term) }

      if matched_term
        {
          safe: false,
          label: "risky_content",
          detail: "内容包含不合规信息（命中：#{matched_term}），已拦截"
        }
      else
        {
          safe: true,
          label: "pass",
          detail: "ok"
        }
      end
    end

    def check_image_safety(bytes:, content_type:, filename:, openid:)
      raw = bytes.to_s.b
      fname = filename.to_s.downcase

      if raw.include?("UNSAFE_IMAGE".b) || fname.include?("unsafe")
        {
          safe: false,
          label: "risky_image",
          detail: "图片未通过微信内容安全检测，已拦截"
        }
      else
        {
          safe: true,
          label: "pass",
          detail: "ok"
        }
      end
    end

    def send_template_message(openid:, template_id:, data:, page: nil)
      message_id = "fake_msg_#{@sent_template_messages.size + 1}"
      record = {
        message_id: message_id,
        openid: openid,
        template_id: template_id,
        data: data,
        page: page,
        sent_at: Time.current
      }
      @sent_template_messages << record
      { delivered: true, message_id: message_id }
    end

    # Register an explicit service_openid -> unionid mapping for Official Account follow tests.
    def register_service_openid(service_openid:, unionid:)
      @service_openid_registry[service_openid.to_s] = unionid.to_s
    end

    def fetch_service_user_unionid(service_openid:)
      @service_openid_registry[service_openid.to_s].presence
    end

    def generate_unlimited_qrcode(scene:, page:, width: 430)
      @generated_qrcodes << { scene: scene, page: page, width: width }
      {
        bytes: MINIMAL_PNG_BYTES.dup,
        content_type: "image/png"
      }
    end

    private

    def deterministic_id(prefix, seed)
      "fake_#{prefix}_#{Digest::SHA256.hexdigest(seed)[0, 16]}"
    end
  end
end
