# Ports & Adapters gateway encapsulating all open-source education AI model calls
# over an OpenAI-compatible protocol (ADR-0002):
# 1) transcribe_voice            (SenseVoiceSmall / ASR)
# 2) analyze_study_images        (Qwen2.5-VL / vision structured JSON extraction)
# 3) compose_educational_content (Qwen / DeepSeek / text & JSON generation)
#
# Enforces a 15-second hard timeout contract across production and tests.
# Production uses OpenaiCompatibleAdapter (SiliconFlow or local Ollama via ENV);
# tests and offline local development inject FakeAdapter.
class AiGateway
  HARD_TIMEOUT_SECONDS = 15

  class Error < StandardError; end
  class TimeoutError < Error; end
  class ConfigurationError < Error; end
  class InvalidResponseError < Error; end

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

    def timeout_seconds
      adapter.respond_to?(:timeout_seconds) ? adapter.timeout_seconds : HARD_TIMEOUT_SECONDS
    end

    def transcribe_voice(audio_bytes:, filename:, content_type:, language: "zh", prompt: nil, context: {})
      adapter.transcribe_voice(
        audio_bytes: audio_bytes,
        filename: filename,
        content_type: content_type,
        language: language,
        prompt: prompt,
        context: context
      )
    end

    def analyze_study_images(task:, images:, prompt: nil, context: {})
      adapter.analyze_study_images(
        task: task,
        images: images,
        prompt: prompt,
        context: context
      )
    end

    def compose_educational_content(task:, prompt:, system_prompt: nil, context: {}, response_format: :json)
      adapter.compose_educational_content(
        task: task,
        prompt: prompt,
        system_prompt: system_prompt,
        context: context,
        response_format: response_format
      )
    end

    private

    def build_default_adapter
      mode = Rails.configuration.x.banduxue.ai_adapter.to_sym
      case mode
      when :openai_compatible, :live
        OpenaiCompatibleAdapter.new
      else
        FakeAdapter.new
      end
    end
  end
end
