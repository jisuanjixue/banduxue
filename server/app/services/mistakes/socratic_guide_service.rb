require "digest"
require "yaml"

module Mistakes
  # Deep domain module owning the Spoiler-Free Socratic Guide Card (防剧透启发式讲题卡)
  # lifecycle:
  # - Version-controlled static YAML prompt strategy & subject/habit fallback templates
  # - On-demand trigger whitelist (Top 3 weak knowledge points, PracticeSheet selection, manual)
  # - PII-scrubbed same-brand content-hash cache reuse (zero duplicate AI calls)
  # - Async execution via Ai::AsyncTaskRunner enforcing 15s hard timeout & graceful ai_fallback
  # - Staff preview, moderated editing, async retry, and strict server-clock in-care guard
  class SocraticGuideService
    IN_CARE_REQUIRED_MESSAGE = "该学员当前未处于在托状态，暂不可生成、编辑或重试防剧透启发式讲题卡"
    PROMPT_CONFIG_PATH = Rails.root.join("config/ai_prompts/socratic_guide_v1.yml")
    FALLBACK_TEMPLATES_PATH = Rails.root.join("config/ai_prompts/socratic_fallback_templates.yml")

    class << self
      def prompt_config(version = MistakeGuideCard::DEFAULT_PROMPT_VERSION)
        @prompt_configs ||= {}
        key = version.to_s.presence || MistakeGuideCard::DEFAULT_PROMPT_VERSION
        @prompt_configs[key] ||= begin
          path = Rails.root.join("config/ai_prompts/socratic_guide_#{key}.yml")
          path = PROMPT_CONFIG_PATH unless File.exist?(path)
          YAML.safe_load_file(path, aliases: false).deep_stringify_keys
        end
      end

      def fallback_templates_config
        @fallback_templates_config ||= YAML.safe_load_file(FALLBACK_TEMPLATES_PATH, aliases: false).deep_stringify_keys
      end

      # Computes a deterministic, PII-free content hash for same-brand cache reuse.
      # Scrubs minor PII (legal name, day-school class, campus name, parent/mobile phones)
      # and normalizes nickname to the neutral placeholder before SHA-256 hashing so identical
      # mistakes across students/campuses in the same brand hit the exact same cache key.
      def compute_content_hash(mistake_record:, prompt_version: MistakeGuideCard::DEFAULT_PROMPT_VERSION)
        student = mistake_record.student
        scrubbed_question = canonical_hash_fragment(mistake_record.question_summary, student: student)
        scrubbed_cause = canonical_hash_fragment(mistake_record.cause_diagnosis, student: student)
        scrubbed_tags = Array(mistake_record.knowledge_tags)
          .map { |tag| canonical_hash_fragment(tag, student: student) }
          .reject(&:empty?)
          .uniq
          .sort

        material = [
          prompt_version.to_s.strip,
          mistake_record.subject.to_s.strip,
          scrubbed_question,
          scrubbed_cause,
          scrubbed_tags.join("|")
        ].join("\u001F")

        Digest::SHA256.hexdigest(material)
      end

      # Auto-trigger whitelist #1: called post-commit after MistakeRecord creation/extraction.
      # Delegates to `enqueue_for_top_weak_mistakes!` so ordinary single mistakes trigger ZERO AI calls.
      def enqueue_if_top_weak_knowledge!(mistake_record:, actor: nil, as_of: Time.current)
        return nil if mistake_record.nil?

        enqueue_for_top_weak_mistakes!(
          student: mistake_record.student,
          mistake_records: [ mistake_record ],
          actor: actor,
          as_of: as_of
        ).first
      end

      def enqueue_for_top_weak_mistakes!(student:, mistake_records:, actor: nil, as_of: Time.current)
        records = Array(mistake_records).compact
        return [] if student.nil? || records.empty? || !student.in_care_on?(today: Date.current)

        top_keys = Memory::LearningMemoryService.top_weak_knowledge_keys_for(student, as_of: as_of)
        return [] if top_keys.empty?

        records.filter_map do |record|
          next if MistakeGuideCard.exists?(mistake_record_id: record.id)

          identity = Memory::LearningMemoryService.knowledge_identity_for(record)
          next unless top_keys.include?([ identity[:subject], identity[:knowledge_code] ])

          enqueue_for_mistake!(
            mistake_record: record,
            trigger_source: MistakeGuideCard::TRIGGER_TOP_WEAK,
            actor: actor,
            bypass_cache: false
          )
        end
      rescue StandardError => e
        Rails.logger.warn(
          "[Mistakes::SocraticGuideService] batch top_weak auto-enqueue skipped for student_id=#{student&.id}: #{e.class}: #{e.message}"
        )
        []
      end

      # Post-commit hook invoked by `Mistakes::Book#update!` when mistake content changes
      # (`subject`, `question_summary`, `cause_diagnosis`, or `knowledge_tags`):
      # 1. If an unpublished card exists whose canonical content_hash changed, updates its
      #    `content_hash` and clears `cache_eligible` without clobbering manual text.
      # 2. If no card exists yet and the updated tags now hit the student's Top 3 weak
      #    knowledge points, triggers on-demand async generation.
      def handle_mistake_updated!(mistake:, actor: nil, as_of: Time.current)
        return nil if mistake.nil?

        card = MistakeGuideCard.find_by(mistake_record_id: mistake.id)
        if card.present?
          return card if card.published?

          new_hash = compute_content_hash(
            mistake_record: mistake,
            prompt_version: card.prompt_version
          )
          if card.content_hash != new_hash
            ActiveRecord::Base.transaction(requires_new: true) do
              locked = MistakeGuideCard.lock.find(card.id)
              next if locked.published?

              locked.update!(
                content_hash: new_hash,
                cache_eligible: false
              )
            end
          end
          return MistakeGuideCard.find(card.id)
        end

        enqueue_if_top_weak_knowledge!(
          mistake_record: mistake,
          actor: actor,
          as_of: as_of
        )
      rescue StandardError => e
        Rails.logger.warn(
          "[Mistakes::SocraticGuideService] handle_mistake_updated! skipped for mistake_id=#{mistake&.id}: #{e.class}: #{e.message}"
        )
        nil
      end

      # Auto-trigger whitelist #2: called after PracticeSheet creation for selected mistakes
      # lacking a ready/published (or in-flight) guide card. Never raises or blocks sheet creation.
      def enqueue_for_practice_sheet!(practice_sheet:, actor: nil)
        return [] if practice_sheet.nil?

        student = practice_sheet.student
        return [] unless student&.in_care_on?(today: Date.current)

        ids = Array(practice_sheet.source_mistake_ids).map(&:to_i).uniq
        return [] if ids.empty?

        mistakes = student.mistake_records
          .includes(:mistake_guide_card, student: [ :campus, :school_class, :bound_parents ])
          .where(id: ids)
          .to_a

        mistakes.filter_map do |mistake|
          existing = mistake.mistake_guide_card
          next if existing.present? && (!existing.ai_fallback? || existing.manually_edited?)

          enqueue_for_mistake!(
            mistake_record: mistake,
            trigger_source: MistakeGuideCard::TRIGGER_PRACTICE_SHEET,
            actor: actor || practice_sheet.created_by_user,
            bypass_cache: false
          )
        end
      rescue StandardError => e
        Rails.logger.warn(
          "[Mistakes::SocraticGuideService] practice_sheet auto-enqueue skipped for sheet_id=#{practice_sheet&.id}: #{e.class}: #{e.message}"
        )
        []
      end

      # Staff GET /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
      def show_for_staff(access:, student_id:, mistake_id:)
        student = access.load_staff_student!(student_id)
        mistake = student.mistake_records.with_associations.find(mistake_id)
        {
          mistake_id: mistake.id,
          mistake: Mistakes::Serializers.mistake(mistake, audience: :staff),
          guide_card: Mistakes::Serializers.guide_card(mistake.mistake_guide_card, audience: :staff)
        }
      end

      # Returns bundled Socratic guide card previews linked to a DailyReport (either attached
      # directly to the report OR extracted/logged for the student on that report_date).
      def bundled_guide_cards_for_daily_report(student:, report:, report_date:)
        scope = student.mistake_records
          .includes(:mistake_guide_card, mistake_guide_card: [ :updated_by_user, :approved_by_user ])
          .joins(:mistake_guide_card)

        scope =
          if report&.id.present?
            scope.where("mistake_records.daily_report_id = ? OR mistake_records.recorded_date = ?", report.id, report_date)
          else
            scope.where(recorded_date: report_date)
          end

        scope.order(:id).map do |mistake|
          {
            mistake_id: mistake.id,
            subject: mistake.subject,
            question_summary: mistake.question_summary,
            knowledge_tags: Array(mistake.knowledge_tags),
            guide_card: Mistakes::Serializers.guide_card(mistake.mistake_guide_card, audience: :staff)
          }
        end
      end

      # Validates & moderates optional inline guide card edits submitted during bundled DailyReport
      # or PracticeSheet confirmation BEFORE opening the publishing DB transaction.
      def prepare_bundled_edits!(student:, actor:, raw_edits:)
        return {} if raw_edits.blank?

        unless raw_edits.is_a?(Array)
          raise DomainError.new(
            code: "invalid_guide_card_edits",
            message: "打包确认的讲题卡微调列表格式无效"
          )
        end

        normalized_entries = raw_edits.map do |entry|
          unless entry.respond_to?(:to_h) || entry.is_a?(Hash)
            raise DomainError.new(
              code: "invalid_guide_card_edits",
              message: "打包确认的讲题卡微调项格式无效"
            )
          end

          raw = (entry.respond_to?(:to_unsafe_h) ? entry.to_unsafe_h : entry.to_h).deep_stringify_keys
          mistake_id = raw["mistake_record_id"] || raw["mistake_id"]
          parsed_id = Integer(mistake_id.to_s, 10)
          raise DomainError.new(code: "invalid_guide_card_edits", message: "讲题卡微调项缺少有效的错题编号") if parsed_id <= 0

          {
            mistake_record_id: parsed_id,
            attrs: raw.slice("step1_focus", "step2_hint", "step3_mini_check", "folded_answer").symbolize_keys
          }
        rescue ArgumentError, TypeError
          raise DomainError.new(code: "invalid_guide_card_edits", message: "讲题卡微调项缺少有效的错题编号")
        end

        ids = normalized_entries.map { |e| e[:mistake_record_id] }.uniq
        cards_by_mistake = MistakeGuideCard
          .includes(:mistake_record)
          .where(student_id: student.id, mistake_record_id: ids)
          .index_by(&:mistake_record_id)

        if cards_by_mistake.size != ids.size
          raise DomainError.new(
            code: "guide_card_not_found",
            message: "打包微调的部分讲题卡不存在或不属于当前学员"
          )
        end

        prepared = {}
        texts_to_moderate = []

        normalized_entries.each do |entry|
          card = cards_by_mistake.fetch(entry[:mistake_record_id])
          ensure_card_editable!(card)
          attrs = entry[:attrs]

          step1 = (attrs.key?(:step1_focus) ? attrs[:step1_focus] : card.step1_focus).to_s.strip
          step2 = (attrs.key?(:step2_hint) ? attrs[:step2_hint] : card.step2_hint).to_s.strip
          step3 = (attrs.key?(:step3_mini_check) ? attrs[:step3_mini_check] : card.step3_mini_check).to_s.strip
          answer = (attrs.key?(:folded_answer) ? attrs[:folded_answer] : card.folded_answer).to_s.strip

          validate_guide_card_texts!(
            step1_focus: step1,
            step2_hint: step2,
            step3_mini_check: step3,
            folded_answer: answer
          )

          texts_to_moderate.concat([ step1, step2, step3, answer ])
          prepared[entry[:mistake_record_id]] = {
            step1_focus: step1,
            step2_hint: step2,
            step3_mini_check: step3,
            folded_answer: answer
          }
        end

        if texts_to_moderate.any?
          Security::ContentModerationGuard.verify_texts!(
            values: texts_to_moderate,
            user: actor,
            student: student,
            campus_id: student.campus_id
          )
        end

        prepared
      end

      # Atomically locks & transitions linked unpublished MistakeGuideCards to `published`
      # inside the caller's DailyReport confirm_send! or PracticeSheet confirm_publish! transaction.
      # Idempotently skips cards already in `published` state and fills deterministic 3-step
      # fallback text if any linked card is still queued/generating so parent release never stalls.
      def publish_bundled_in_transaction!(student:, mistake_ids:, actor:, published_via:, prepared_edits: {}, now: Time.current)
        unless MistakeGuideCard::PUBLISHED_VIAS.include?(published_via.to_s)
          raise ArgumentError, "Unsupported published_via: #{published_via}"
        end

        ids = Array(mistake_ids).map(&:to_i).select(&:positive?).uniq
        return [] if ids.empty?

        cards = MistakeGuideCard
          .includes(:mistake_record)
          .where(student_id: student.id, mistake_record_id: ids)
          .order(:id)
          .lock
          .to_a

        published_cards = []
        cards.each do |card|
          next if card.published?

          edit_attrs = prepared_edits[card.mistake_record_id]
          template = nil
          fallback_needed = false

          step1 = (edit_attrs ? edit_attrs[:step1_focus] : card.step1_focus).to_s.strip
          step2 = (edit_attrs ? edit_attrs[:step2_hint] : card.step2_hint).to_s.strip
          step3 = (edit_attrs ? edit_attrs[:step3_mini_check] : card.step3_mini_check).to_s.strip
          answer = (edit_attrs ? edit_attrs[:folded_answer] : card.folded_answer).to_s.strip

          if step1.empty? || step2.empty? || step3.empty? || answer.empty?
            template ||= fallback_template_for(card.mistake_record)
            step1 = template[:step1_focus] if step1.empty?
            step2 = template[:step2_hint] if step2.empty?
            step3 = template[:step3_mini_check] if step3.empty?
            answer = template[:folded_answer] if answer.empty?
            fallback_needed = true
          end

          update_attrs = {
            status: MistakeGuideCard::STATUS_PUBLISHED,
            step1_focus: step1,
            step2_hint: step2,
            step3_mini_check: step3,
            folded_answer: answer,
            answer_default_folded: true,
            approved_by_user: actor,
            approved_at: now,
            published_via: published_via.to_s
          }

          if edit_attrs.present?
            update_attrs[:manually_edited] = true
            update_attrs[:cache_eligible] = false
            update_attrs[:fallback_reason] = nil
            update_attrs[:updated_by_user] = actor
          elsif fallback_needed
            update_attrs[:cache_eligible] = false
            update_attrs[:fallback_reason] ||= MistakeGuideCard::FALLBACK_REASON_AI_TIMEOUT
            update_attrs[:generated_at] ||= now
          end

          card.update!(update_attrs)
          published_cards << card
        end

        published_cards
      end

      # Staff POST /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
      # Manual on-demand trigger protected by real-time server-clock in-care guard.
      def generate_manual!(access:, actor:, student_id:, mistake_id:)
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: IN_CARE_REQUIRED_MESSAGE,
          today: Date.current
        )
        mistake = student.mistake_records.with_associations.find(mistake_id)
        existing = mistake.mistake_guide_card

        if existing.present?
          if existing.published?
            raise DomainError.new(
              code: "guide_card_already_published",
              message: "该错题的防剧透启发式讲题卡已确认放行，无需重复生成"
            )
          end

          if existing.draft? || existing.in_flight?
            return {
              created: false,
              mistake_id: mistake.id,
              guide_card: Mistakes::Serializers.guide_card(existing, audience: :staff)
            }
          end
        end

        card = enqueue_for_mistake!(
          mistake_record: mistake,
          trigger_source: MistakeGuideCard::TRIGGER_MANUAL,
          actor: actor,
          bypass_cache: false
        )
        reloaded = MistakeGuideCard.includes(:updated_by_user, :approved_by_user).find(card.id)
        {
          created: true,
          mistake_id: mistake.id,
          guide_card: Mistakes::Serializers.guide_card(reloaded, audience: :staff)
        }
      end

      # Staff PATCH /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
      # Allows tutors/managers to refine the 3-step anti-spoiler hints & folded answer before release.
      def update_for_staff!(access:, actor:, student_id:, mistake_id:, attributes:)
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: IN_CARE_REQUIRED_MESSAGE,
          today: Date.current
        )
        mistake = student.mistake_records.find(mistake_id)
        card = mistake.mistake_guide_card
        if card.nil?
          raise DomainError.new(
            code: "guide_card_not_found",
            message: "该错题尚未生成防剧透启发式讲题卡，请先点击生成",
            http_status: :not_found
          )
        end
        ensure_card_editable!(card)

        next_step1 = attributes.key?(:step1_focus) ? attributes[:step1_focus].to_s.strip : card.step1_focus.to_s.strip
        next_step2 = attributes.key?(:step2_hint) ? attributes[:step2_hint].to_s.strip : card.step2_hint.to_s.strip
        next_step3 = attributes.key?(:step3_mini_check) ? attributes[:step3_mini_check].to_s.strip : card.step3_mini_check.to_s.strip
        next_answer = attributes.key?(:folded_answer) ? attributes[:folded_answer].to_s.strip : card.folded_answer.to_s.strip

        validate_guide_card_texts!(
          step1_focus: next_step1,
          step2_hint: next_step2,
          step3_mini_check: next_step3,
          folded_answer: next_answer
        )

        Security::ContentModerationGuard.verify_texts!(
          values: [ next_step1, next_step2, next_step3, next_answer ],
          user: actor,
          student: student,
          campus_id: student.campus_id
        )

        ActiveRecord::Base.transaction do
          locked = MistakeGuideCard.lock.find(card.id)
          ensure_card_editable!(locked)

          final_step1 = attributes.key?(:step1_focus) ? next_step1 : locked.step1_focus.to_s.strip
          final_step2 = attributes.key?(:step2_hint) ? next_step2 : locked.step2_hint.to_s.strip
          final_step3 = attributes.key?(:step3_mini_check) ? next_step3 : locked.step3_mini_check.to_s.strip
          final_answer = attributes.key?(:folded_answer) ? next_answer : locked.folded_answer.to_s.strip

          validate_guide_card_texts!(
            step1_focus: final_step1,
            step2_hint: final_step2,
            step3_mini_check: final_step3,
            folded_answer: final_answer
          )

          # Tutor-edited cards NEVER enter shared brand cache, and manually saving an
          # `ai_fallback` card promotes it to a ready `draft` so PracticeSheet selection
          # will never overwrite tutor edits.
          update_attrs = {
            step1_focus: final_step1,
            step2_hint: final_step2,
            step3_mini_check: final_step3,
            folded_answer: final_answer,
            answer_default_folded: true,
            manually_edited: true,
            cache_eligible: false,
            updated_by_user: actor
          }
          if locked.ai_fallback?
            update_attrs[:status] = MistakeGuideCard::STATUS_DRAFT
            update_attrs[:fallback_reason] = nil
          end

          locked.update!(update_attrs)
        end

        reloaded = MistakeGuideCard.includes(:updated_by_user, :approved_by_user).find(card.id)
        {
          mistake_id: mistake.id,
          guide_card: Mistakes::Serializers.guide_card(reloaded, audience: :staff)
        }
      end

      # Staff POST /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card/retry
      # Explicitly retries generation ONLY for an `ai_fallback` card (bypasses cache).
      def retry_for_staff!(access:, actor:, student_id:, mistake_id:)
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: IN_CARE_REQUIRED_MESSAGE,
          today: Date.current
        )
        mistake = student.mistake_records.find(mistake_id)
        card = mistake.mistake_guide_card
        if card.nil?
          raise DomainError.new(
            code: "guide_card_not_found",
            message: "该错题尚未生成防剧透启发式讲题卡，请先点击触发生成",
            http_status: :not_found
          )
        end
        unless card.can_retry?
          raise DomainError.new(
            code: "guide_card_not_retryable",
            message: "仅降级模板状态的启发式讲题卡支持异步重试生成"
          )
        end

        card = enqueue_for_mistake!(
          mistake_record: mistake,
          trigger_source: card.trigger_source,
          actor: actor,
          bypass_cache: true
        )
        reloaded = MistakeGuideCard.includes(:updated_by_user, :approved_by_user).find(card.id)
        {
          mistake_id: mistake.id,
          guide_card: Mistakes::Serializers.guide_card(reloaded, audience: :staff)
        }
      end

      # Atomically creates or re-queues the MistakeGuideCard row and enqueues Solid Queue execution.
      def enqueue_for_mistake!(mistake_record:, trigger_source:, actor: nil, bypass_cache: false)
        prompt_version = MistakeGuideCard::DEFAULT_PROMPT_VERSION
        hash = compute_content_hash(mistake_record: mistake_record, prompt_version: prompt_version)
        card = nil

        ActiveRecord::Base.transaction(requires_new: true) do
          existing = MistakeGuideCard.lock.find_by(mistake_record_id: mistake_record.id)
          if existing.present?
            return existing if existing.published? || existing.in_flight?

            existing.update!(
              status: MistakeGuideCard::STATUS_QUEUED,
              prompt_version: prompt_version,
              content_hash: hash,
              cache_hit: false,
              cache_eligible: false,
              fallback_reason: nil,
              trigger_source: trigger_source,
              answer_default_folded: true,
              updated_by_user: actor || existing.updated_by_user
            )
            card = existing
          else
            card = MistakeGuideCard.create!(
              campus_id: mistake_record.campus_id,
              student_id: mistake_record.student_id,
              mistake_record_id: mistake_record.id,
              status: MistakeGuideCard::STATUS_QUEUED,
              prompt_version: prompt_version,
              content_hash: hash,
              cache_hit: false,
              cache_eligible: false,
              manually_edited: false,
              fallback_reason: nil,
              trigger_source: trigger_source,
              answer_default_folded: true,
              created_by_user: actor,
              updated_by_user: actor
            )
          end
        end

        Mistakes::GenerateGuideCardJob.perform_later(
          guide_card_id: card.id,
          bypass_cache: bypass_cache
        )
        card.reload
      rescue ActiveRecord::RecordNotUnique
        MistakeGuideCard.find_by!(mistake_record_id: mistake_record.id)
      end

      # Executed asynchronously by Mistakes::GenerateGuideCardJob via Ai::AsyncTaskRunner.
      # Guarantees:
      # 1. Expired/archived students are skipped before any AI call.
      # 2. Same-brand content-hash cache hit reuses non-fallback card with ZERO AiGateway call.
      # 3. Cache miss scrubs all minor PII before invoking AiGateway under 15s hard timeout.
      # 4. Timeout, malformed JSON, moderation failure, or AI error falls back deterministically
      #    to subject + habit standard 3-step template with status `ai_fallback` (never raising).
      def execute!(guide_card_id:, bypass_cache: false)
        started_monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

        Ai::AsyncTaskRunner.run(
          model_class: MistakeGuideCard,
          record_id: guide_card_id,
          claim_from_status: MistakeGuideCard::STATUS_QUEUED,
          expected_status: MistakeGuideCard::STATUS_GENERATING,
          includes: [
            :created_by_user,
            :updated_by_user,
            :mistake_record,
            { student: [ :campus, :school_class, :bound_parents, { care_group: :lead_tutor_user } ] }
          ],
          log_tag: "Mistakes::SocraticGuideService",
          before_ai: ->(card) {
            student = card.student
            mistake = card.mistake_record
            if student.nil? || mistake.nil? || !student.in_care_on?(today: Date.current)
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                template = fallback_template_for(mistake)
                locked.update!(
                  status: MistakeGuideCard::STATUS_AI_FALLBACK,
                  cache_hit: false,
                  cache_eligible: false,
                  fallback_reason: MistakeGuideCard::FALLBACK_REASON_STUDENT_NOT_IN_CARE,
                  step1_focus: locked.step1_focus.presence || template[:step1_focus],
                  step2_hint: locked.step2_hint.presence || template[:step2_hint],
                  step3_mini_check: locked.step3_mini_check.presence || template[:step3_mini_check],
                  folded_answer: locked.folded_answer.presence || template[:folded_answer],
                  answer_default_folded: true,
                  generation_duration_ms: elapsed_ms(started_monotonic),
                  generated_at: Time.current
                )
              end
            end

            content_hash = compute_content_hash(
              mistake_record: mistake,
              prompt_version: card.prompt_version
            )
            personalized = Memory::LearningMemoryService.personalized_profile_present?(student)

            unless bypass_cache || personalized
              cached = MistakeGuideCard
                .cache_candidates(content_hash: content_hash, prompt_version: card.prompt_version)
                .where.not(id: card.id)
                .first
              if cached.present?
                Ai::AsyncTaskRunner.halt! do |locked, _prep|
                  locked.update!(
                    status: MistakeGuideCard::STATUS_DRAFT,
                    content_hash: content_hash,
                    cache_hit: true,
                    cache_eligible: true,
                    manually_edited: false,
                    fallback_reason: nil,
                    step1_focus: cached.step1_focus,
                    step2_hint: cached.step2_hint,
                    step3_mini_check: cached.step3_mini_check,
                    folded_answer: cached.folded_answer,
                    answer_default_folded: true,
                    generation_duration_ms: elapsed_ms(started_monotonic),
                    generated_at: Time.current
                  )
                end
              end
            end

            prompt_bundle = build_scrubbed_prompt_bundle(
              student: student,
              mistake: mistake,
              prompt_version: card.prompt_version,
              include_personal_memory: personalized
            )

            {
              content_hash: content_hash,
              cache_eligible: !prompt_bundle[:personalized],
              prompt_bundle: prompt_bundle
            }
          },
          ai_call: ->(_card, prep) {
            bundle = prep[:prompt_bundle]
            AiGateway.compose_educational_content(
              task: :socratic_guide_card,
              system_prompt: bundle[:system_prompt],
              prompt: bundle[:prompt],
              context: bundle[:context],
              response_format: :json
            )
          },
          parse_result: ->(card, ai_result, _prep) {
            parse_and_validate_ai_output!(ai_result, student: card.student)
          },
          moderate_texts: ->(_card, parsed, _prep) {
            [ parsed[:step1_focus], parsed[:step2_hint], parsed[:step3_mini_check], parsed[:folded_answer] ]
          },
          moderation_context: ->(card, _prep) {
            {
              user: card.updated_by_user || card.created_by_user,
              student: card.student,
              campus_id: card.campus_id,
              allow_deferred_when_no_openid: true
            }
          },
          on_commit: ->(locked, parsed, _extra, prep) {
            locked.update!(
              status: MistakeGuideCard::STATUS_DRAFT,
              content_hash: prep[:content_hash],
              cache_hit: false,
              cache_eligible: prep[:cache_eligible] == true,
              manually_edited: false,
              fallback_reason: nil,
              step1_focus: parsed[:step1_focus],
              step2_hint: parsed[:step2_hint],
              step3_mini_check: parsed[:step3_mini_check],
              folded_answer: parsed[:folded_answer],
              answer_default_folded: true,
              generation_duration_ms: elapsed_ms(started_monotonic),
              generated_at: Time.current
            )
          },
          on_failure: ->(locked, failure_kind, error, prep) {
            mistake = locked.mistake_record
            template = fallback_template_for(mistake)
            reason = resolve_fallback_reason(failure_kind: failure_kind, error: error)
            hash = prep&.dig(:content_hash) || compute_content_hash(
              mistake_record: mistake,
              prompt_version: locked.prompt_version
            )
            preserve_manual = locked.manually_edited?

            locked.update!(
              status: MistakeGuideCard::STATUS_AI_FALLBACK,
              content_hash: hash,
              cache_hit: false,
              cache_eligible: false,
              fallback_reason: reason,
              step1_focus: preserve_manual ? (locked.step1_focus.presence || template[:step1_focus]) : template[:step1_focus],
              step2_hint: preserve_manual ? (locked.step2_hint.presence || template[:step2_hint]) : template[:step2_hint],
              step3_mini_check: preserve_manual ? (locked.step3_mini_check.presence || template[:step3_mini_check]) : template[:step3_mini_check],
              folded_answer: preserve_manual ? (locked.folded_answer.presence || template[:folded_answer]) : template[:folded_answer],
              answer_default_folded: true,
              generation_duration_ms: elapsed_ms(started_monotonic),
              generated_at: Time.current
            )
          }
        )
      end

      # Classifies a mistake into one of the deterministic habit/cause fallback categories.
      def classify_habit_category(mistake_record)
        return "default" if mistake_record.nil?

        cfg = fallback_templates_config
        keywords_map = cfg["category_keywords"] || {}
        cause_text = mistake_record.cause_diagnosis.to_s
        combined_text = [
          cause_text,
          mistake_record.question_summary.to_s,
          Array(mistake_record.knowledge_tags).join(" ")
        ].join(" ")

        # Check explicit cause_diagnosis first so primary habit diagnosis wins, then combined text.
        [ cause_text, combined_text ].each do |haystack|
          next if haystack.blank?

          keywords_map.each do |category, words|
            if Array(words).any? { |w| haystack.include?(w.to_s) }
              return category.to_s
            end
          end
        end

        "default"
      end

      def fallback_template_for(mistake_record)
        cfg = fallback_templates_config
        templates = cfg["templates"] || {}
        subject = mistake_record&.subject.to_s
        category = classify_habit_category(mistake_record)

        subject_map = templates[subject] || templates["default"] || {}
        entry = subject_map[category] || subject_map["default"] || templates.dig("default", "default") || {}

        {
          habit_category: category,
          step1_focus: entry["step1_focus"].to_s.strip,
          step2_hint: entry["step2_hint"].to_s.strip,
          step3_mini_check: entry["step3_mini_check"].to_s.strip,
          folded_answer: entry["folded_answer"].to_s.strip
        }
      end

      private

      # Scrubs all minor PII AND replaces BOTH student.full_name and student.nickname
      # with the neutral placeholder ("该学员") so guide card prompts and outputs stay
      # completely student-agnostic and safe across brand cache boundaries.
      def scrub_neutral_text(raw_text, student:, max_length: nil)
        scrubbed = Privacy::MinorTextScrubber.scrub_for_ai(raw_text.to_s, student: student)
        return "" if scrubbed.empty?

        neutral = Privacy::MinorTextScrubber::STUDENT_PLACEHOLDER
        [ student&.full_name, student&.nickname ]
          .filter_map { |name| name.to_s.strip.presence }
          .uniq
          .sort_by { |name| -name.length }
          .each do |name|
            scrubbed = scrubbed.gsub(name, neutral)
          end

        max_length.present? ? scrubbed.slice(0, max_length.to_i) : scrubbed
      end

      def canonical_hash_fragment(raw_text, student:)
        scrubbed = scrub_neutral_text(raw_text, student: student)
        return "" if scrubbed.empty?

        scrubbed.gsub(/\s+/, " ").strip.downcase
      end

      def build_scrubbed_prompt_bundle(student:, mistake:, prompt_version:, include_personal_memory: nil)
        cfg = prompt_config(prompt_version)
        scrubbed_summary = scrub_neutral_text(mistake.question_summary, student: student)
        scrubbed_cause = scrub_neutral_text(mistake.cause_diagnosis, student: student)
        scrubbed_tags = Array(mistake.knowledge_tags)
          .map { |t| scrub_neutral_text(t, student: student) }
          .reject(&:empty?)

        system_prompt = scrub_neutral_text(cfg["system_prompt"].to_s, student: student)
        rendered_user_prompt = format(
          cfg["user_prompt_template"].to_s,
          grade: student.grade,
          subject: mistake.subject,
          prompt_version: prompt_version,
          knowledge_tags: scrubbed_tags.join("、"),
          question_summary: scrubbed_summary,
          cause_diagnosis: scrubbed_cause
        ).strip

        has_personal = include_personal_memory.nil? ? Memory::LearningMemoryService.personalized_profile_present?(student) : include_personal_memory
        memory_context = has_personal ? Memory::LearningMemoryService.prompt_context_for(student) : ""
        combined_prompt =
          if memory_context.present?
            "#{rendered_user_prompt}\n\n#{memory_context}"
          else
            rendered_user_prompt
          end

        {
          personalized: memory_context.present?,
          system_prompt: system_prompt,
          prompt: scrub_neutral_text(combined_prompt, student: student),
          context: {
            student_nickname: Privacy::MinorTextScrubber::STUDENT_PLACEHOLDER,
            grade: student.grade,
            subject: mistake.subject,
            prompt_version: prompt_version,
            knowledge_tags: scrubbed_tags,
            question_summary: scrubbed_summary,
            cause_diagnosis: scrubbed_cause,
            habit_category: classify_habit_category(mistake)
          }
        }
      end

      def parse_and_validate_ai_output!(ai_result, student:)
        data =
          if ai_result.is_a?(Hash)
            raw_data = ai_result[:data] || ai_result["data"]
            raw_data.is_a?(Hash) ? raw_data.deep_stringify_keys : {}
          else
            {}
          end

        step1 = sanitize_ai_field(data["step1_focus"], student: student, max_len: MistakeGuideCard::MAX_STEP_LENGTH)
        step2 = sanitize_ai_field(data["step2_hint"], student: student, max_len: MistakeGuideCard::MAX_STEP_LENGTH)
        step3 = sanitize_ai_field(data["step3_mini_check"], student: student, max_len: MistakeGuideCard::MAX_STEP_LENGTH)
        answer = sanitize_ai_field(data["folded_answer"], student: student, max_len: MistakeGuideCard::MAX_ANSWER_LENGTH)

        if step1.empty? || step2.empty? || step3.empty? || answer.empty?
          raise AiGateway::InvalidResponseError, "AI 返回的防剧透启发式讲题卡缺少必需的四段结构字段"
        end

        {
          step1_focus: step1,
          step2_hint: step2,
          step3_mini_check: step3,
          folded_answer: answer
        }
      end

      def sanitize_ai_field(value, student:, max_len:)
        return "" unless value.is_a?(String)

        scrub_neutral_text(value, student: student, max_length: max_len)
      end

      def ensure_card_editable!(card)
        if card.published?
          raise DomainError.new(
            code: "guide_card_already_published",
            message: "该启发式讲题卡已确认放行给家长，锁定快照不可再修改"
          )
        end
        if card.in_flight?
          raise DomainError.new(
            code: "guide_card_generating",
            message: "启发式讲题卡正在生成中，请稍候完成后再编辑"
          )
        end
      end

      def resolve_fallback_reason(failure_kind:, error:)
        return MistakeGuideCard::FALLBACK_REASON_AI_TIMEOUT if failure_kind == :timeout
        return MistakeGuideCard::FALLBACK_REASON_CONTENT_SAFETY if failure_kind == :content_safety
        return MistakeGuideCard::FALLBACK_REASON_INVALID_RESPONSE if error.is_a?(AiGateway::InvalidResponseError)

        MistakeGuideCard::FALLBACK_REASON_AI_ERROR
      end

      def elapsed_ms(started_monotonic)
        ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_monotonic) * 1000).round
      end

      def validate_guide_card_texts!(step1_focus:, step2_hint:, step3_mini_check:, folded_answer:)
        if step1_focus.empty? || step2_hint.empty? || step3_mini_check.empty? || folded_answer.empty?
          raise DomainError.new(
            code: "invalid_guide_card_content",
            message: "三步启发引导（圈题眼、提示思路、同类小检验）与折叠参考答案均不能为空"
          )
        end

        if step1_focus.length > MistakeGuideCard::MAX_STEP_LENGTH ||
           step2_hint.length > MistakeGuideCard::MAX_STEP_LENGTH ||
           step3_mini_check.length > MistakeGuideCard::MAX_STEP_LENGTH
          raise DomainError.new(
            code: "guide_card_step_too_long",
            message: "每步启发引导文本最多 #{MistakeGuideCard::MAX_STEP_LENGTH} 字"
          )
        end

        if folded_answer.length > MistakeGuideCard::MAX_ANSWER_LENGTH
          raise DomainError.new(
            code: "guide_card_answer_too_long",
            message: "折叠参考答案最多 #{MistakeGuideCard::MAX_ANSWER_LENGTH} 字"
          )
        end
      end
    end
  end
end
