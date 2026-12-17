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

    def transcribe_voice(audio_bytes:, filename:, content_type:, language: "zh", prompt: nil, context: {}, student: nil, neutral_student: false)
      scrubbed_prompt, _unused, scrubbed_context = scrub_outbound_inputs(
        prompt: prompt,
        system_prompt: nil,
        context: context,
        student: student,
        neutral_student: neutral_student
      )

      adapter.transcribe_voice(
        audio_bytes: audio_bytes,
        filename: filename,
        content_type: content_type,
        language: language,
        prompt: scrubbed_prompt,
        context: scrubbed_context
      )
    end

    def analyze_study_images(task:, images:, prompt: nil, context: {}, student: nil, neutral_student: false)
      scrubbed_prompt, _unused, scrubbed_context = scrub_outbound_inputs(
        prompt: prompt,
        system_prompt: nil,
        context: context,
        student: student,
        neutral_student: neutral_student
      )

      adapter.analyze_study_images(
        task: task,
        images: images,
        prompt: scrubbed_prompt,
        context: scrubbed_context
      )
    end

    def compose_educational_content(task:, prompt:, system_prompt: nil, context: {}, response_format: :json, student: nil, neutral_student: false)
      scrubbed_prompt, scrubbed_system_prompt, scrubbed_context = scrub_outbound_inputs(
        prompt: prompt,
        system_prompt: system_prompt,
        context: context,
        student: student,
        neutral_student: neutral_student
      )

      adapter.compose_educational_content(
        task: task,
        prompt: scrubbed_prompt,
        system_prompt: scrubbed_system_prompt,
        context: scrubbed_context,
        response_format: response_format
      )
    end

    private

    def scrub_outbound_inputs(prompt:, system_prompt:, context:, student:, neutral_student:)
      return [ prompt, system_prompt, context ] if student.nil?

      scrub_str = ->(text) do
        return nil if text.nil?

        Privacy::MinorTextScrubber.scrub_ai_payload(
          text.to_s,
          student: student,
          neutral_student: neutral_student
        )
      end

      [
        scrub_str.call(prompt),
        scrub_str.call(system_prompt),
        Privacy::MinorTextScrubber.scrub_ai_payload(
          context || {},
          student: student,
          neutral_student: neutral_student
        )
      ]
    end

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
