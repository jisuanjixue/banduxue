require "timeout"

module Ai
  # Single deep execution module sitting above AiGateway, Security::ContentModerationGuard,
  # Student in-care freeze guards, and ActiveRecord row locks for ALL asynchronous AI workflows
  # (DailyReport, MistakeExtraction, PracticeSheet, GrowthReport, MistakeGuideCard,
  # StudentTutoringProfile synthesis, and GuestDiagnosis).
  #
  # Hard invariants enforced in one place:
  # 1. Optional row-locked `claim_from_status -> expected_status` transition prevents duplicate workers.
  # 2. Optional `require_in_care: true` enforces BOTH pre-AI and commit-time TOCTOU `in_care_on?`
  #    guards so expired/archived students never invoke AiGateway and mid-flight expirations never commit.
  # 3. Strict `AiGateway.timeout_seconds` (15s) hard deadline wraps ONLY `AiGateway` calls—never
  #    WeChat content moderation or local PDF rendering.
  # 4. Post-AI text moderation resolves a real staff `wechat_openid` via ContentModerationGuard.
  # 5. Terminal writes acquire a PostgreSQL row lock and verify expected status before committing.
  class AsyncTaskRunner
    STUDENT_AI_INCLUDES = [ :campus, :school_class, :bound_parents, { care_group: :lead_tutor_user } ].freeze

    # Internal control-flow signal used by `before_ai` or `parse_result` to terminate
    # cleanly under a row-locked CAS check (e.g., missing media, cache hit, or empty extraction)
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
        preload_student_context: false,
        require_in_care: false,
        in_care_date: nil,
        on_not_in_care: nil,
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
        effective_includes =
          if preload_student_context
            Array(includes) + [ { student: STUDENT_AI_INCLUDES } ]
          else
            Array(includes)
          end

        record = load_or_claim_record(
          model_class: model_class,
          record_id: record_id,
          claim_from_status: claim_from_status,
          expected_status: expected_status,
          includes: effective_includes
        )
        return :skipped if record.nil?

        check_date = in_care_date || Date.current
        if require_in_care && !record.student&.in_care_on?(today: check_date)
          commit_if_expected_status!(
            model_class: model_class,
            record_id: record.id,
            expected_status: expected_status
          ) do |locked|
            on_not_in_care&.call(locked, nil)
          end
          return :halted
        end

        prep = nil
        prep = before_ai.call(record) if before_ai

        parsed, extra = execute_ai_pipeline!(
          record: record,
          prep: prep,
          ai_call: ai_call,
          parse_result: parse_result,
          moderate_texts: moderate_texts,
          moderation_context: moderation_context,
          after_moderation: after_moderation
        )

        commit_if_expected_status!(
          model_class: model_class,
          record_id: record.id,
          expected_status: expected_status,
          require_in_care: require_in_care,
          in_care_date: check_date,
          on_not_in_care: on_not_in_care,
          prep: prep
        ) do |locked|
          on_commit.call(locked, parsed, extra, prep)
        end
      rescue ShortCircuit => sc
        commit_if_expected_status!(
          model_class: model_class,
          record_id: record_id,
          expected_status: expected_status,
          require_in_care: require_in_care,
          in_care_date: check_date,
          on_not_in_care: on_not_in_care,
          prep: prep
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

      # Unified student-scoped execution entry for stateless/non-status AI tasks
      # (such as Memory::ProfileSynthesizer weekly L3 synthesis).
      # Enforces pre-AI + commit-time TOCTOU in-care guards, 15s AI-only timeout, and moderation.
      def run_for_student(
        student_id:,
        reference_date: Date.current,
        log_tag: nil,
        on_missing: nil,
        on_not_in_care: nil,
        before_ai: nil,
        ai_call:,
        parse_result: nil,
        moderate_texts: nil,
        moderation_context: nil,
        after_moderation: nil,
        on_commit:,
        on_failure:
      )
        student = Student.includes(*STUDENT_AI_INCLUDES).find_by(id: student_id)
        return (on_missing ? on_missing.call(student_id) : :missing) if student.nil?

        unless student.in_care_on?(today: reference_date)
          return (on_not_in_care ? on_not_in_care.call(student) : :not_in_care)
        end

        prep = nil
        prep = before_ai.call(student) if before_ai

        parsed, extra = execute_ai_pipeline!(
          record: student,
          prep: prep,
          ai_call: ai_call,
          parse_result: parse_result,
          moderate_texts: moderate_texts,
          moderation_context: moderation_context,
          after_moderation: after_moderation
        )

        ActiveRecord::Base.transaction do
          fresh_student = Student.lock.find_by(id: student.id)
          if fresh_student&.in_care_on?(today: reference_date)
            on_commit.call(fresh_student, parsed, extra, prep)
          else
            on_not_in_care ? on_not_in_care.call(fresh_student || student) : :not_in_care
          end
        end
      rescue ShortCircuit => sc
        sc.commit_proc&.call(student, prep)
      rescue AiGateway::TimeoutError => e
        on_failure.call(:timeout, e, prep)
      rescue Security::ContentModerationGuard::RejectedError => e
        on_failure.call(:content_safety, e, prep)
      rescue AiGateway::Error, StandardError => e
        tag = log_tag.presence || "Ai::AsyncTaskRunner"
        Rails.logger.warn("[#{tag}] student_id=#{student_id} async AI failed (#{e.class}): #{e.message}")
        on_failure.call(:error, e, prep)
      end

      private

      def execute_ai_pipeline!(record:, prep:, ai_call:, parse_result:, moderate_texts:, moderation_context:, after_moderation:)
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
        [ parsed, extra ]
      end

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

      def commit_if_expected_status!(
        model_class:,
        record_id:,
        expected_status:,
        require_in_care: false,
        in_care_date: Date.current,
        on_not_in_care: nil,
        prep: nil
      )
        ActiveRecord::Base.transaction do
          locked = model_class.lock.find_by(id: record_id)
          if locked.nil? || locked.status != expected_status
            :stale
          elsif require_in_care && !Student.find_by(id: locked.student_id)&.in_care_on?(today: in_care_date)
            on_not_in_care&.call(locked, prep)
            :not_in_care
          else
            yield locked
            :committed
          end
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
