require "base64"
require "json"
require "net/http"
require "securerandom"
require "timeout"
require "uri"

# Production OpenAI-compatible HTTP adapter for AiGateway (ADR-0002).
# Works seamlessly with domestic hosted open-source model platforms (e.g., SiliconFlow)
# or a local private Ollama / vLLM OpenAI-compatible endpoint purely via ENV config.
class AiGateway
  class OpenaiCompatibleAdapter
    DEFAULT_BASE_URL = "https://api.siliconflow.cn/v1"
    DEFAULT_VOICE_MODEL = "FunAudioLLM/SenseVoiceSmall"
    DEFAULT_VISION_MODEL = "Qwen/Qwen2.5-VL-72B-Instruct"
    DEFAULT_TEXT_MODEL = "Qwen/Qwen2.5-72B-Instruct"
    LOCAL_HOSTS = [ "127.0.0.1", "localhost", "::1", "host.docker.internal" ].freeze

    attr_reader :base_url, :voice_model, :vision_model, :text_model, :timeout_seconds

    def initialize(
      base_url: ENV.fetch("AI_GATEWAY_BASE_URL", DEFAULT_BASE_URL),
      api_key: ENV["AI_GATEWAY_API_KEY"],
      voice_model: ENV.fetch("AI_VOICE_MODEL", DEFAULT_VOICE_MODEL),
      vision_model: ENV.fetch("AI_VISION_MODEL", DEFAULT_VISION_MODEL),
      text_model: ENV.fetch("AI_TEXT_MODEL", DEFAULT_TEXT_MODEL),
      timeout_seconds: ENV.fetch("AI_GATEWAY_TIMEOUT_SECONDS", AiGateway::HARD_TIMEOUT_SECONDS)
    )
      @base_url = base_url.to_s.strip.chomp("/")
      @api_key = api_key.to_s.strip
      @voice_model = voice_model.to_s.strip
      @vision_model = vision_model.to_s.strip
      @text_model = text_model.to_s.strip
      @timeout_seconds = clamp_timeout(timeout_seconds)
    end

    def adapter_name
      "openai_compatible"
    end

    def local_endpoint?
      uri = URI(@base_url)
      LOCAL_HOSTS.include?(uri.host.to_s.downcase)
    rescue URI::InvalidURIError
      false
    end

    def transcribe_voice(audio_bytes:, filename:, content_type:, language: "zh", prompt: nil, context: {})
      ensure_configured!
      boundary = "----BanduxueAiVoice#{SecureRandom.hex(8)}"
      safe_filename = filename.to_s.gsub(/["\r\n]/, "_")

      fields = [
        [ "model", @voice_model ],
        [ "language", language.to_s ]
      ]
      fields << [ "prompt", prompt.to_s ] if prompt.present?

      body = "".b
      fields.each do |name, value|
        body << "--#{boundary}\r\n".b
        body << "Content-Disposition: form-data; name=\"#{name}\"\r\n\r\n".b
        body << "#{value}\r\n".b
      end
      body << "--#{boundary}\r\n".b
      body << "Content-Disposition: form-data; name=\"file\"; filename=\"#{safe_filename}\"\r\n".b
      body << "Content-Type: #{content_type.presence || 'audio/mpeg'}\r\n\r\n".b
      body << audio_bytes.to_s.b
      body << "\r\n--#{boundary}--\r\n".b

      uri = endpoint_uri("/audio/transcriptions")
      request = Net::HTTP::Post.new(uri)
      apply_auth_header!(request)
      request["Content-Type"] = "multipart/form-data; boundary=#{boundary}"
      request.body = body

      parsed = parse_json_body(execute_http(uri, request))
      text = parsed["text"].to_s.strip
      raise AiGateway::InvalidResponseError, "语音转写结果为空" if text.empty?

      { text: text, model: @voice_model, adapter: adapter_name }
    end

    def analyze_study_images(task:, images:, prompt: nil, context: {})
      ensure_configured!
      image_list = Array(images)
      raise AiGateway::Error, "请至少提供一张待识别的学习图片" if image_list.empty?

      content_parts = [
        { type: "text", text: prompt.presence || default_vision_prompt(task: task, context: context) }
      ]
      image_list.each do |img|
        mime = img[:content_type].presence || "image/jpeg"
        encoded = Base64.strict_encode64(img[:bytes].to_s.b)
        content_parts << {
          type: "image_url",
          image_url: { url: "data:#{mime};base64,#{encoded}" }
        }
      end

      payload = {
        model: @vision_model,
        temperature: 0.1,
        response_format: { type: "json_object" },
        messages: [
          {
            role: "system",
            content: "你是伴读学小学晚托教研助教。严格返回合法 JSON，禁止输出多余解释文字。"
          },
          { role: "user", content: content_parts }
        ]
      }

      raw_content = chat_completion(payload)
      parsed = extract_json_object!(raw_content)

      if task.to_sym == :extract_homework_list
        items = normalize_homework_items(parsed["items"] || parsed["homework_items"])
        {
          items: items,
          raw_summary: parsed["summary"].to_s,
          model: @vision_model,
          adapter: adapter_name
        }
      else
        parsed.deep_symbolize_keys.merge(model: @vision_model, adapter: adapter_name)
      end
    end

    def compose_educational_content(task:, prompt:, system_prompt: nil, context: {}, response_format: :json)
      ensure_configured!
      messages = []
      if system_prompt.present?
        messages << { role: "system", content: system_prompt.to_s }
      else
        messages << {
          role: "system",
          content: "你是伴读学小学晚托辅导助手，语气温暖专业、聚焦习惯养成与作业记录，严格遵循输出格式要求。"
        }
      end
      messages << { role: "user", content: prompt.to_s }

      payload = {
        model: @text_model,
        temperature: 0.3,
        messages: messages
      }
      payload[:response_format] = { type: "json_object" } if response_format.to_sym == :json

      raw_content = chat_completion(payload)
      data = response_format.to_sym == :json ? extract_json_object!(raw_content).deep_symbolize_keys : {}

      {
        content: raw_content,
        data: data,
        model: @text_model,
        adapter: adapter_name
      }
    end

    private

    def clamp_timeout(value)
      parsed = Integer(value)
      parsed.clamp(1, AiGateway::HARD_TIMEOUT_SECONDS)
    rescue ArgumentError, TypeError
      AiGateway::HARD_TIMEOUT_SECONDS
    end

    def ensure_configured!
      if @base_url.blank?
        raise AiGateway::ConfigurationError, "缺少 AI_GATEWAY_BASE_URL 环境变量"
      end

      if @api_key.blank? && !local_endpoint?
        raise AiGateway::ConfigurationError, "云端 AI 网关缺少 AI_GATEWAY_API_KEY 环境变量"
      end
    end

    def endpoint_uri(path)
      URI("#{@base_url}#{path}")
    rescue URI::InvalidURIError => e
      raise AiGateway::ConfigurationError, "无效的 AI_GATEWAY_BASE_URL：#{e.message}"
    end

    def apply_auth_header!(request)
      request["Authorization"] = "Bearer #{@api_key}" if @api_key.present?
      request["Accept"] = "application/json"
    end

    def chat_completion(payload)
      uri = endpoint_uri("/chat/completions")
      request = Net::HTTP::Post.new(uri)
      apply_auth_header!(request)
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(payload)

      parsed = parse_json_body(execute_http(uri, request))
      content = parsed.dig("choices", 0, "message", "content").to_s.strip
      raise AiGateway::InvalidResponseError, "AI 返回内容为空" if content.empty?

      content
    end

    def execute_http(uri, request)
      response = Timeout.timeout(@timeout_seconds) do
        Net::HTTP.start(
          uri.host,
          uri.port,
          use_ssl: uri.scheme == "https",
          open_timeout: [ 5, @timeout_seconds ].min,
          read_timeout: @timeout_seconds,
          write_timeout: @timeout_seconds
        ) do |http|
          http.request(request)
        end
      end

      unless response.is_a?(Net::HTTPSuccess)
        raise AiGateway::Error, "AI 接口返回异常状态（HTTP #{response.code}）"
      end

      response
    rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, Timeout::Error, Errno::ETIMEDOUT
      raise AiGateway::TimeoutError, "AI 接口响应超时（已达 #{@timeout_seconds} 秒上限）"
    rescue AiGateway::Error
      raise
    rescue StandardError => e
      raise AiGateway::Error, "AI 接口调用失败：#{e.message}"
    end

    def parse_json_body(response)
      JSON.parse(response.body.to_s)
    rescue JSON::ParserError => e
      raise AiGateway::InvalidResponseError, "AI 返回非合法 JSON：#{e.message}"
    end

    def extract_json_object!(raw_text)
      cleaned = raw_text.to_s.strip
        .sub(/\A```(?:json)?\s*/i, "")
        .sub(/\s*```\z/, "")
      parsed = JSON.parse(cleaned)
      raise AiGateway::InvalidResponseError, "AI 返回结构不是 JSON 对象" unless parsed.is_a?(Hash)

      parsed
    rescue JSON::ParserError => e
      raise AiGateway::InvalidResponseError, "AI 结构化结果解析失败：#{e.message}"
    end

    def default_vision_prompt(task:, context:)
      case task.to_sym
      when :extract_homework_list
        class_name = context[:school_class_name].presence || "小学班级"
        grade = context[:grade].presence || "小学"
        <<~PROMPT.strip
          请识别图片中的学校作业通知或黑板板书（#{class_name}，#{grade}年级），拆解为分科作业条目数组。
          严格返回 JSON 对象：{"summary":"简短概述","items":[{"subject":"语文|数学|英语|科学|习惯与阅读|其他","title":"具体作业内容","estimated_minutes":20}]}。
          要求：estimated_minutes 为 5 到 120 的整数；若图片模糊无法识别请返回 {"summary":"","items":[]}。
        PROMPT
      else
        "请分析上传的学习图片，并以严格 JSON 对象返回结构化结果。"
      end
    end

    def normalize_homework_items(raw_items)
      Array(raw_items).filter_map do |entry|
        next unless entry.is_a?(Hash)

        subject = entry["subject"].to_s.strip.presence || "其他"
        title = entry["title"].to_s.strip
        next if title.empty?

        minutes = begin
          Integer(entry["estimated_minutes"]).clamp(5, 180)
        rescue ArgumentError, TypeError
          20
        end

        {
          subject: subject.slice(0, 30),
          title: title.slice(0, 200),
          estimated_minutes: minutes
        }
      end
    end
  end
end
