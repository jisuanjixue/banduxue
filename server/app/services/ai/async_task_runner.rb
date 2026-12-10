require "timeout"

module Ai
  # Deep orchestration module sitting above AiGateway, Security::ContentModerationGuard,
  # and ActiveRecord row locks for all asynchronous Solid Queue AI workflows
  # (DailyReport, MistakeExtraction, PracticeSheet, GrowthReport, and future GuestDiagnosis).
  #
  # Hard invariants enforced in one place:
  # 1. Optional row-locked `claim_from_status -> expected_status` transition prevents duplicate workers.
  # 2. Strict `AiGateway.timeout_seconds` (15s) hard deadline wraps ONLY `AiGateway` calls—never
  #    WeChat content moderation or local PDF rendering—so external moderation jitter cannot
  #    misclassify as AI timeout.
  # 3. Post-AI text moderation resolves a real staff `wechat_openid` via ContentModerationGuard.
  # 4. Every terminal write (success, short-circuit, or failure) acquires a PostgreSQL row lock
  #    and re-verifies `status == expected_status` so slow jobs never overwrite manual edits,
  #    standard templates, or already-sent reports.
  class AsyncTaskRunner
    # Internal control-flow signal used by `before_ai` or `parse_result` to terminate
    # cleanly under a row-locked CAS check (e.g., missing media or empty mistake extraction)
    # without being logged or misclassified as an unexpected AI failure.
    class ShortCircuit < StandardError
      attr_reader :commit_proc

      def initialize(&block)
        @commit_proc = block
        super("async_ai_task_short_circuit")
      end
    end

    class << self
      # Helper invoked inside `before_ai` or `parse_result` to commit a custom non-error
      # terminal state under the runner's row-locked CAS guard.
      def halt!(&block)
        raise ShortCircuit.new(&block)
      end

      def run(
        model_class:,
        record_id:,
        expected_status:,
        claim_from_status: nil,
        includes: [],
        log_tag: nil,
        before_ai: nil,
        ai_call:,
        parse_result: nil,
        moderate_texts: nil,
        moderation_context: nil,
        after_moderation: nil,
        on_commit:,
        on_failure:
      )
        record = load_or_claim_record(
          model_class: model_class,
          record_id: record_id,
          claim_from_status: claim_from_status,
          expected_status: expected_status,
          includes: includes
        )
        return :skipped if record.nil?

        prep = nil
        prep = before_ai.call(record) if before_ai

        # Strictly bound ONLY the AiGateway invocation(s) to the 15s ADR-0002 hard deadline.
        raw_result = Timeout.timeout(AiGateway.timeout_seconds, AiGateway::TimeoutError) do
          ai_call.call(record, prep)
        end

        parsed = parse_result ? parse_result.call(record, raw_result, prep) : raw_result

        run_post_ai_moderation!(
          record: record,
          parsed: parsed,
          prep: prep,
          moderate_texts: moderate_texts,
          moderation_context: moderation_context
        )

        extra = after_moderation ? after_moderation.call(record, parsed, prep) : nil

        commit_if_expected_status!(
          model_class: model_class,
          record_id: record.id,
          expected_status: expected_status
        ) do |locked|
          on_commit.call(locked, parsed, extra, prep)
        end
      rescue ShortCircuit => sc
        commit_if_expected_status!(
          model_class: model_class,
          record_id: record_id,
          expected_status: expected_status
        ) do |locked|
          sc.commit_proc.call(locked, prep) if sc.commit_proc
        end
        :halted
      rescue AiGateway::TimeoutError => e
        handle_failure!(
          model_class: model_class,
          record_id: record_id,
          expected_status: expected_status,
          failure_kind: :timeout,
          error: e,
          prep: prep,
          on_failure: on_failure
        )
      rescue Security::ContentModerationGuard::RejectedError => e
        handle_failure!(
          model_class: model_class,
          record_id: record_id,
          expected_status: expected_status,
          failure_kind: :content_safety,
          error: e,
          prep: prep,
          on_failure: on_failure
        )
      rescue AiGateway::Error, StandardError => e
        tag = log_tag.presence || model_class.name
        Rails.logger.warn("[#{tag}] record_id=#{record_id} async AI failed (#{e.class}): #{e.message}")
        handle_failure!(
          model_class: model_class,
          record_id: record_id,
          expected_status: expected_status,
          failure_kind: :error,
          error: e,
          prep: prep,
          on_failure: on_failure
        )
      end

      private

      def load_or_claim_record(model_class:, record_id:, claim_from_status:, expected_status:, includes:)
        relation = includes.any? ? model_class.includes(*includes) : model_class

        if claim_from_status.present?
          ActiveRecord::Base.transaction do
            record = relation.lock.find_by(id: record_id)
            return nil if record.nil? || record.status != claim_from_status

            record.update!(status: expected_status)
            record
          end
        else
          record = relation.find_by(id: record_id)
          return nil if record.nil? || record.status != expected_status

          record
        end
      end

      def run_post_ai_moderation!(record:, parsed:, prep:, moderate_texts:, moderation_context:)
        return unless moderate_texts

        texts = Array(moderate_texts.call(record, parsed, prep))
        return if texts.empty?

        ctx = moderation_context ? moderation_context.call(record, prep) : {}
        Security::ContentModerationGuard.verify_texts!(
          values: texts,
          user: ctx[:user],
          student: ctx[:student],
          campus_id: ctx[:campus_id],
          allow_deferred_when_no_openid: ctx[:allow_deferred_when_no_openid] == true,
          scene: ctx[:scene] || Security::ContentModerationGuard::SCENE_COMMENT
        )
      end

      def commit_if_expected_status!(model_class:, record_id:, expected_status:)
        ActiveRecord::Base.transaction do
          locked = model_class.lock.find_by(id: record_id)
          return :stale if locked.nil? || locked.status != expected_status

          yield locked
          :committed
        end
      end

      def handle_failure!(model_class:, record_id:, expected_status:, failure_kind:, error:, prep:, on_failure:)
        commit_if_expected_status!(
          model_class: model_class,
          record_id: record_id,
          expected_status: expected_status
        ) do |locked|
          on_failure.call(locked, failure_kind, error, prep)
        end
        :failed
      end
    end
  end
end
