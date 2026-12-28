require "net/http"
require "json"
require "uri"
require "securerandom"

# Production WechatGateway adapter talking to official WeChat Mini Program & Service Account APIs.
class WechatGateway
  class LiveAdapter
    API_BASE = "https://api.weixin.qq.com"
    HTTP_OPEN_TIMEOUT = 5
    HTTP_READ_TIMEOUT = 10

    def initialize(
      mini_app_id: ENV["WECHAT_MINI_APP_ID"],
      mini_app_secret: ENV["WECHAT_MINI_APP_SECRET"],
      service_app_id: ENV["WECHAT_SERVICE_APP_ID"],
      service_app_secret: ENV["WECHAT_SERVICE_APP_SECRET"]
    )
      @mini_app_id = mini_app_id
      @mini_app_secret = mini_app_secret
      @service_app_id = service_app_id
      @service_app_secret = service_app_secret
    end

    def adapter_name
      "live"
    end

    # Exchanges only wx.login() code for verified openid/unionid (available on personal Mini Programs).
    def exchange_login_code(login_code:)
      ensure_mini_credentials!
      session_data = get_json(
        "/sns/jscode2session",
        appid: @mini_app_id,
        secret: @mini_app_secret,
        js_code: login_code,
        grant_type: "authorization_code"
      )
      raise WechatGateway::AuthError, "微信登录换取失败：#{session_data['errmsg']}" if session_data["errcode"].to_i != 0

      openid = session_data["openid"].to_s.strip
      raise WechatGateway::AuthError, "未能获取微信 OpenID" if openid.empty?

      {
        openid: openid,
        unionid: session_data["unionid"].presence
      }
    end

    def exchange_login_and_phone(login_code:, phone_code:)
      ensure_mini_credentials!
      session_data = get_json(
        "/sns/jscode2session",
        appid: @mini_app_id,
        secret: @mini_app_secret,
        js_code: login_code,
        grant_type: "authorization_code"
      )
      raise WechatGateway::AuthError, "微信登录换取失败：#{session_data['errmsg']}" if session_data["errcode"].to_i != 0

      token = fetch_mini_access_token
      phone_data = post_json("/wxa/business/getuserphonenumber?access_token=#{token}", { code: phone_code })
      raise WechatGateway::AuthError, "微信手机号换取失败：#{phone_data['errmsg']}" if phone_data["errcode"].to_i != 0

      phone_number = phone_data.dig("phone_info", "purePhoneNumber") || phone_data.dig("phone_info", "phoneNumber")
      raise WechatGateway::AuthError, "未能获取微信绑定手机号" if phone_number.blank?

      {
        openid: session_data.fetch("openid"),
        unionid: session_data["unionid"],
        phone_number: phone_number.to_s
      }
    end

    def check_text_safety(content:, openid:, scene: 2)
      token = fetch_mini_access_token
      payload = {
        content: content.to_s,
        version: 2,
        scene: scene,
        openid: openid.to_s
      }
      data = post_json("/wxa/msg_sec_check?access_token=#{token}", payload)
      suggest = data.dig("result", "suggest")
      if data.key?("errcode") && data["errcode"] == 0 && suggest == "pass"
        { safe: true, label: "pass", detail: "ok" }
      else
        {
          safe: false,
          label: data.dig("result", "label")&.to_s || "risky_content",
          detail: data["errmsg"].presence || "文本内容未通过微信安全检测"
        }
      end
    end

    def check_image_safety(bytes:, content_type:, filename:, openid:)
      token = fetch_mini_access_token
      boundary = "----BanduxueWechatBoundary#{SecureRandom.hex(8)}"
      safe_filename = filename.to_s.gsub(/["\r\n]/, "_")
      body = "".b
      body << "--#{boundary}\r\n".b
      body << "Content-Disposition: form-data; name=\"media\"; filename=\"#{safe_filename}\"\r\n".b
      body << "Content-Type: #{content_type}\r\n\r\n".b
      body << bytes.to_s.b
      body << "\r\n--#{boundary}--\r\n".b

      uri = URI("#{API_BASE}/wxa/img_sec_check?access_token=#{token}")
      req = Net::HTTP::Post.new(uri)
      req["Content-Type"] = "multipart/form-data; boundary=#{boundary}"
      req.body = body

      res = execute_http(uri, req)
      data = parse_json!(res.body, context: "图片安全检测")
      if data.key?("errcode") && data["errcode"] == 0
        { safe: true, label: "pass", detail: "ok" }
      else
        { safe: false, label: "risky_image", detail: data["errmsg"].presence || "图片内容未通过微信安全检测" }
      end
    end

    def send_template_message(openid:, template_id:, data:, page: nil)
      # ADR-0012: Gracefully skip Service Account pushes during personal-entity pilot when unset.
      unless service_account_configured?
        Rails.logger.info(
          "[WechatGateway::LiveAdapter] skipping template message (WECHAT_SERVICE_APP_ID/SECRET not configured)"
        )
        return { delivered: false, skipped: true, reason: "service_account_not_configured" }
      end

      token = fetch_service_access_token
      payload = {
        touser: openid,
        template_id: template_id,
        data: normalize_template_data(data)
      }
      if page.present?
        payload[:miniprogram] = { appid: @mini_app_id, pagepath: page }
      end

      res = post_json("/cgi-bin/message/template/send?access_token=#{token}", payload)
      raise WechatGateway::Error, "服务号模板消息发送失败：#{res['errmsg']}" if res["errcode"].to_i != 0

      { delivered: true, message_id: res["msgid"].to_s }
    end

    def fetch_service_user_unionid(service_openid:)
      token = fetch_service_access_token
      data = get_json("/cgi-bin/user/info", access_token: token, openid: service_openid, lang: "zh_CN")
      raise WechatGateway::Error, "获取服务号用户信息失败：#{data['errmsg']}" if data["errcode"].to_i != 0

      data["unionid"].presence
    end

    def generate_unlimited_qrcode(scene:, page:, width: 430)
      token = fetch_mini_access_token
      uri = URI("#{API_BASE}/wxa/getwxacodeunlimit?access_token=#{token}")
      req = Net::HTTP::Post.new(uri)
      req["Content-Type"] = "application/json"
      req.body = JSON.generate({ scene: scene, page: page, width: width })

      res = execute_http(uri, req)
      if res["content-type"].to_s.include?("application/json")
        err = parse_json!(res.body, context: "小程序码生成")
        raise WechatGateway::Error, "小程序码生成失败：#{err['errmsg']}"
      end

      { bytes: res.body.b, content_type: res["content-type"].presence || "image/png" }
    end

    private

    def ensure_mini_credentials!
      if @mini_app_id.blank? || @mini_app_secret.blank?
        raise WechatGateway::ConfigurationError, "缺少 WECHAT_MINI_APP_ID 或 WECHAT_MINI_APP_SECRET 环境变量"
      end
    end

    def fetch_mini_access_token
      ensure_mini_credentials!
      fetch_access_token("wechat:mini_access_token:#{@mini_app_id}", @mini_app_id, @mini_app_secret)
    end

    def service_account_configured?
      @service_app_id.present? && @service_app_secret.present?
    end

    def fetch_service_access_token
      if @service_app_id.blank? || @service_app_secret.blank?
        raise WechatGateway::ConfigurationError, "缺少 WECHAT_SERVICE_APP_ID 或 WECHAT_SERVICE_APP_SECRET 环境变量"
      end

      fetch_access_token("wechat:service_access_token:#{@service_app_id}", @service_app_id, @service_app_secret)
    end

    def fetch_access_token(cache_key, app_id, app_secret)
      Rails.cache.fetch(cache_key, expires_in: 110.minutes) do
        data = get_json("/cgi-bin/token", grant_type: "client_credential", appid: app_id, secret: app_secret)
        raise WechatGateway::Error, "获取微信 access_token 失败：#{data['errmsg']}" if data["access_token"].blank?

        data["access_token"]
      end
    end

    def get_json(path, query_params)
      uri = URI("#{API_BASE}#{path}")
      uri.query = URI.encode_www_form(query_params)
      req = Net::HTTP::Get.new(uri)
      parse_json!(execute_http(uri, req).body, context: path)
    end

    def post_json(path, payload)
      uri = URI("#{API_BASE}#{path}")
      req = Net::HTTP::Post.new(uri)
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(payload)
      parse_json!(execute_http(uri, req).body, context: path)
    end

    def parse_json!(raw_body, context:)
      JSON.parse(raw_body.to_s)
    rescue JSON::ParserError => e
      raise WechatGateway::Error, "微信接口响应解析失败（#{context}）：#{e.message}"
    end

    # Normalizes caller-supplied template fields into WeChat's required `{ key: { value: "..." } }`
    # structure and enforces WeChat's 20-character limit on `thing*` fields.
    def normalize_template_data(raw_data)
      return {} unless raw_data.is_a?(Hash)

      raw_data.each_with_object({}) do |(key, entry), acc|
        key_str = key.to_s
        raw_val = entry.is_a?(Hash) ? (entry[:value] || entry["value"]).to_s : entry.to_s
        formatted = key_str.start_with?("thing") ? raw_val.slice(0, 20) : raw_val
        acc[key_str] = { value: formatted }
      end
    end

    def execute_http(uri, request)
      Net::HTTP.start(
        uri.host,
        uri.port,
        use_ssl: uri.scheme == "https",
        open_timeout: HTTP_OPEN_TIMEOUT,
        read_timeout: HTTP_READ_TIMEOUT
      ) do |http|
        http.request(request)
      end
    rescue StandardError => e
      raise WechatGateway::Error, "微信接口请求异常：#{e.message}"
    end
  end
end
