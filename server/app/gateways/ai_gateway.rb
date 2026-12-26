require "timeout"

# Ports & Adapters gateway encapsulating all open-source education AI model calls
# over an OpenAI-compatible protocol (ADR-0002):
# 1) transcribe_voice            (SenseVoiceSmall / ASR)
# 2) analyze_study_images        (Qwen2.5-VL / vision structured JSON extraction)
# 3) compose_educational_content (Qwen / DeepSeek / text & JSON generation)
#
# Centrally enforces:
# - Outbound minor privacy scrubbing via Privacy::MinorTextScrubber before crossing the seam.
# - A strict 15-second hard timeout ceiling across ALL adapters (production, fake, or custom)
#   and across composite multi-step AI calls via `AiGateway.with_deadline`.
class AiGateway
  HARD_TIMEOUT_SECONDS = 15
  DEADLINE_THREAD_KEY = :banduxue_ai_gateway_deadline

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

    # Temporarily swaps the active AI adapter for the duration of a block and restores
    # the previous adapter unconditionally, keeping test overrides isolated.
    def with_adapter(custom_adapter)
      previous_adapter = @adapter
      @adapter = custom_adapter
      yield
    ensure
      @adapter = previous_adapter
    end

    def adapter_name
      adapter.adapter_name
    end

    # Returns the active timeout strictly clamped to (0, HARD_TIMEOUT_SECONDS].
    # Supports positive Float values (e.g. 0.05s) for fast timeout tests while
    # preserving whole Integer values (e.g. 15) for /api/v1/health JSON stability.
    def timeout_seconds
      raw = adapter.respond_to?(:timeout_seconds) ? adapter.timeout_seconds : HARD_TIMEOUT_SECONDS
      clamp_timeout(raw)
    end

    def clamp_timeout(raw_value)
      return HARD_TIMEOUT_SECONDS if raw_value.nil?

      parsed = Float(raw_value)
      return HARD_TIMEOUT_SECONDS unless parsed.finite? && parsed.positive?

      clamped = [ parsed, HARD_TIMEOUT_SECONDS.to_f ].min
      clamped == clamped.to_i ? clamped.to_i : clamped
    rescue ArgumentError, TypeError
      HARD_TIMEOUT_SECONDS
    end

    # Returns remaining wall-clock budget (in seconds) within an active `with_deadline`
    # scope, or the clamped fallback timeout when called outside a composite deadline.
    def remaining_timeout_seconds(fallback: timeout_seconds)
      active_deadline = Thread.current[DEADLINE_THREAD_KEY]
      return clamp_timeout(fallback) if active_deadline.nil?

      remaining = active_deadline - monotonic_now
      return 0.0 if remaining <= 0

      [ remaining, HARD_TIMEOUT_SECONDS.to_f ].min
    end

    # Enforces a monotonic deadline clamped to (0, HARD_TIMEOUT_SECONDS].
    # Nested calls inherit and intersect the outer deadline so multi-step AI flows
    # (e.g. voice ASR + LLM report generation) share one combined <= 15s budget.
    def with_deadline(seconds: nil)
      requested_budget = seconds.nil? ? timeout_seconds : clamp_timeout(seconds)
      now = monotonic_now
      candidate_deadline = now + requested_budget
      previous_deadline = Thread.current[DEADLINE_THREAD_KEY]
      effective_deadline =
        if previous_deadline
          [ previous_deadline, candidate_deadline ].min
        else
          candidate_deadline
        end

      remaining = effective_deadline - now
      # Guard against Ruby's `Timeout.timeout(0)` semantics (0 means wait forever).
      raise TimeoutError, timeout_error_message if remaining <= 0

      Thread.current[DEADLINE_THREAD_KEY] = effective_deadline
      Timeout.timeout(remaining, TimeoutError, timeout_error_message) do
        yield
      end
    ensure
      Thread.current[DEADLINE_THREAD_KEY] = previous_deadline
    end

    def transcribe_voice(audio_bytes:, filename:, content_type:, language: "zh", prompt: nil, context: {}, student: nil, neutral_student: false)
      dispatch_with_seam(
        prompt: prompt,
        system_prompt: nil,
        context: context,
        student: student,
        neutral_student: neutral_student
      ) do |scrubbed_prompt, _unused, scrubbed_context|
        adapter.transcribe_voice(
          audio_bytes: audio_bytes,
          filename: filename,
          content_type: content_type,
          language: language,
          prompt: scrubbed_prompt,
          context: scrubbed_context
        )
      end
    end

    def analyze_study_images(task:, images:, prompt: nil, context: {}, student: nil, neutral_student: false)
      dispatch_with_seam(
        prompt: prompt,
        system_prompt: nil,
        context: context,
        student: student,
        neutral_student: neutral_student
      ) do |scrubbed_prompt, _unused, scrubbed_context|
        adapter.analyze_study_images(
          task: task,
          images: images,
          prompt: scrubbed_prompt,
          context: scrubbed_context
        )
      end
    end

    def compose_educational_content(task:, prompt:, system_prompt: nil, context: {}, response_format: :json, student: nil, neutral_student: false)
      dispatch_with_seam(
        prompt: prompt,
        system_prompt: system_prompt,
        context: context,
        student: student,
        neutral_student: neutral_student
      ) do |scrubbed_prompt, scrubbed_system_prompt, scrubbed_context|
        adapter.compose_educational_content(
          task: task,
          prompt: scrubbed_prompt,
          system_prompt: scrubbed_system_prompt,
          context: scrubbed_context,
          response_format: response_format
        )
      end
    end

    private

    # Central seam execution path: always scrub minor PII before invoking any adapter,
    # then enforce the monotonic <= 15s deadline across every adapter implementation.
    def dispatch_with_seam(prompt:, system_prompt:, context:, student:, neutral_student:)
      scrubbed_prompt, scrubbed_system_prompt, scrubbed_context = scrub_outbound_inputs(
        prompt: prompt,
        system_prompt: system_prompt,
        context: context,
        student: student,
        neutral_student: neutral_student
      )

      with_deadline do
        yield(scrubbed_prompt, scrubbed_system_prompt, scrubbed_context)
      end
    end

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def timeout_error_message
      "AI 接口响应超时（已达 #{timeout_seconds} 秒上限）"
    end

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
