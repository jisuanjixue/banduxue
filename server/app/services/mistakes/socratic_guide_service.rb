module Mistakes
  # Single authoritative deep module owning the entire Spoiler-Free Socratic Guide Card
  # (防剧透启发式讲题卡) lifecycle across Staff, Parent, async AI generation, domain hooks,
  # and two-phase bundled human-gate release (DailyReport & PracticeSheet):
  # - Staff & Parent authorization-gated reads (unpublished cards return 403 to Parents)
  # - Moderated staff editing, manual generation, and async fallback retry
  # - On-demand auto-trigger whitelists (Top 3 weak knowledge points, PracticeSheet selection)
  # - PII-scrubbed same-brand cache reuse + 15s Ai::AsyncTaskRunner fallback execution
  # - Two-phase bundled release (pre-tx WeChat moderation -> in-tx row-locked publish)
  # - Precomputed DailyReport previews & published counts (keeping serializers SQL-free)
  class SocraticGuideService
    IN_CARE_REQUIRED_MESSAGE = "该学员当前未处于在托状态，暂不可生成、编辑或重试防剧透启发式讲题卡"

    # Immutable two-phase release handle bridging pre-transaction WeChat moderation
    # (`prepare_release`) and in-transaction row-locked publishing (`commit!`).
    class ReleasePlan
      def initialize(source:, student:, actor:, published_via:, raw_mistake_ids:, prepared_edits:)
        @source = source
        @student = student
        @actor = actor
        @published_via = published_via
        @raw_mistake_ids = raw_mistake_ids
        @prepared_edits = prepared_edits.freeze
      end

      # Preview target IDs prior to opening a DB transaction so out-of-scope edits fail fast
      # with `invalid_mistake_selection` before editability checks or WeChat moderation.
      def preview_target_ids!
        resolve_target_ids!(@source)
      end

      # Executes inside the caller's PostgreSQL transaction (after locking the DailyReport
      # or PracticeSheet). Enforces strict target-set consistency and atomically locks &
      # publishes eligible guide cards. Returns newly published MistakeGuideCard records.
      def commit!(now: Time.current, source: nil)
        effective_source = source || @source
        unless effective_source.is_a?(@source.class) && effective_source.id == @source.id
          raise ArgumentError, "ReleasePlan source mismatch: expected #{@source.class}##{@source.id}"
        end

        target_ids = resolve_target_ids!(effective_source)
        assert_edits_within_targets!(target_ids)
        lock_and_publish!(target_ids: target_ids, now: now)
      end

      private

      def resolve_target_ids!(effective_source)
        case effective_source
        when DailyReport
          if @raw_mistake_ids.nil?
            MistakeGuideCard.for_daily_report(
              student_id: @student.id,
              report_id: effective_source.id,
              report_date: effective_source.report_date
            ).pluck(:mistake_record_id)
          else
            explicit_ids = normalize_ids(@raw_mistake_ids)
            if explicit_ids.any? && @student.mistake_records.where(id: explicit_ids).count != explicit_ids.size
              raise DomainError.new(
                code: "invalid_mistake_selection",
                message: "打包放行包含不属于当前学员的错题记录"
              )
            end
            explicit_ids
          end
        when PracticeSheet
          sheet_source_ids = normalize_ids(effective_source.source_mistake_ids)
          if @raw_mistake_ids.nil?
            sheet_source_ids
          else
            explicit_ids = normalize_ids(@raw_mistake_ids)
            if (explicit_ids - sheet_source_ids).any?
              raise DomainError.new(
                code: "invalid_mistake_selection",
                message: "打包放行的错题必须属于当前巩固练习卷"
              )
            end
            explicit_ids
          end
        else
          raise ArgumentError, "Unsupported release source: #{effective_source.class}"
        end
      end

      def normalize_ids(raw)
        Array(raw).map(&:to_i).select(&:positive?).uniq
      end

      def assert_edits_within_targets!(target_ids)
        return if (@prepared_edits.keys - target_ids).empty?

        raise DomainError.new(
          code: "invalid_mistake_selection",
          message: "微调的讲题卡未包含在本次打包放行列表中"
        )
      end

      def lock_and_publish!(target_ids:, now:)
        return [] if target_ids.empty?

        cards = MistakeGuideCard
          .includes(:mistake_record)
          .where(student_id: @student.id, mistake_record_id: target_ids)
          .order(:id)
          .lock
          .to_a

        fallback_loader = ->(mistake_record) { PromptCatalog.fallback_template_for(mistake_record) }

        cards.each_with_object([]) do |card, published_cards|
          changed = card.publish_in_bundle!(
            actor: @actor,
            published_via: @published_via,
            now: now,
            edit_texts: @prepared_edits[card.mistake_record_id],
            fallback_loader: fallback_loader
          )
          published_cards << card if changed
        end
      end
    end

    class << self
      # --- Interactive Staff & Parent Endpoints ---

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

      # Parent GET /api/v1/parent/students/:student_id/mistakes/:id/guide_card
      # Rejects unpublished (`queued`, `generating`, `draft`, `ai_fallback`) cards with 403
      # while preserving historical read-only access for bound parents after student expiry.
      def show_for_parent(access:, student_id:, mistake_id:)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        record = student.mistake_records.parent_visible.with_associations.find(mistake_id)
        card = record.mistake_guide_card

        if card.nil?
          raise DomainError.new(
            code: "guide_card_not_found",
            message: "该错题暂未配置防剧透启发式讲题卡",
            http_status: :not_found
          )
        end

        unless card.published?
          raise Access::DeniedError.new(
            code: "guide_card_not_published",
            message: "该防剧透启发式讲题卡尚未经辅导老师确认放行，暂不可查看"
          )
        end

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          readonly_expired_notice: Mistakes::Serializers.expired_readonly_notice(student),
          mistake_id: record.id,
          guide_card: Mistakes::Serializers.guide_card(card, audience: :parent)
        }
      end

      # Staff POST /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
      def generate_manual!(access:, student_id:, mistake_id:, actor: access.user)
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
      # Validates and moderates outside the DB lock, then persists under row lock.
      def update_for_staff!(access:, student_id:, mistake_id:, attributes:, actor: access.user)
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

        attrs = normalize_guide_attributes(attributes)
        card.assert_editable!
        candidate_texts = card.merged_guide_texts(attrs)
        MistakeGuideCard.validate_guide_texts!(**candidate_texts)

        Security::ContentModerationGuard.verify_texts!(
          values: candidate_texts.values,
          user: actor,
          student: student,
          campus_id: student.campus_id
        )

        ActiveRecord::Base.transaction do
          locked = MistakeGuideCard.lock.find(card.id)
          final_texts = locked.merged_guide_texts(attrs)
          locked.apply_manual_edit!(texts: final_texts, actor: actor)
        end

        reloaded = MistakeGuideCard.includes(:updated_by_user, :approved_by_user).find(card.id)
        {
          mistake_id: mistake.id,
          guide_card: Mistakes::Serializers.guide_card(reloaded, audience: :staff)
        }
      end

      # Staff POST /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card/retry
      def retry_for_staff!(access:, student_id:, mistake_id:, actor: access.user)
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

      # --- Two-Phase Bundled Release & DailyReport Projections ---

      # Phase 1 (MUST run before opening a DB transaction): validates inline edits and
      # executes WeChat content moderation, returning an immutable `ReleasePlan`.
      # Automatically infers `published_via` from `source` (`DailyReport` or `PracticeSheet`).
      def prepare_release(source:, actor:, student: source&.student, mistake_ids: nil, edits: nil)
        published_via = resolve_published_via!(source)
        if student.nil? || student.id != source.student_id
          raise ArgumentError, "Release source does not belong to the given student"
        end

        plan = ReleasePlan.new(
          source: source,
          student: student,
          actor: actor,
          published_via: published_via,
          raw_mistake_ids: mistake_ids,
          prepared_edits: {}
        )
        allowed_target_ids = plan.preview_target_ids!
        prepared_edits = prepare_bundle_edits!(
          student: student,
          actor: actor,
          raw_edits: edits,
          allowed_target_ids: allowed_target_ids
        )

        ReleasePlan.new(
          source: source,
          student: student,
          actor: actor,
          published_via: published_via,
          raw_mistake_ids: mistake_ids,
          prepared_edits: prepared_edits
        )
      end

      # Staff DailyReport drawer previews for bundled review before confirm_send!.
      def daily_report_previews(student:, report:, report_date:)
        MistakeGuideCard
          .for_daily_report(student_id: student.id, report_id: report&.id, report_date: report_date)
          .includes(:updated_by_user, :approved_by_user, :mistake_record)
          .order("mistake_records.id ASC")
          .map do |card|
            mistake = card.mistake_record
            {
              mistake_id: mistake.id,
              subject: mistake.subject,
              question_summary: mistake.question_summary,
              knowledge_tags: Array(mistake.knowledge_tags),
              guide_card: Mistakes::Serializers.guide_card(card, audience: :staff)
            }
          end
      end

      # Precomputed count of published guide cards linked to a DailyReport so serializers stay SQL-free.
      def published_count_for_daily_report(report)
        return 0 if report.nil?

        MistakeGuideCard
          .published
          .for_daily_report(student_id: report.student_id, report_id: report.id, report_date: report.report_date)
          .distinct
          .count
      end

      # --- Non-Blocking Post-Commit Domain Hooks ---

      # Auto-trigger whitelist #1: accepts a single MistakeRecord or an Array of MistakeRecords.
      # Only mistakes whose knowledge point hits the student's Top 3 weak list enqueue AI work.
      def enqueue_for_top_weak!(mistakes:, student: nil, actor: nil, as_of: Time.current)
        records = Array(mistakes).compact
        resolved_student = student || records.first&.student
        return [] if resolved_student.nil? || records.empty? || !resolved_student.in_care_on?(today: Date.current)

        top_keys = Memory::LearningMemoryService.top_weak_knowledge_keys_for(resolved_student, as_of: as_of)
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
          "[Mistakes::SocraticGuideService] top_weak auto-enqueue skipped for student_id=#{resolved_student&.id}: #{e.class}: #{e.message}"
        )
        []
      end

      # Post-commit hook invoked by `Mistakes::Book#update!` when mistake content changes:
      # updates content_hash + clears cache_eligible on unpublished cards without overwriting
      # manual edits, or auto-enqueues if updated tags now enter the student's Top 3 weak list.
      def handle_mistake_updated!(mistake:, actor: nil, as_of: Time.current)
        return nil if mistake.nil?

        card = MistakeGuideCard.find_by(mistake_record_id: mistake.id)
        if card.present?
          return card if card.published?

          new_hash = PromptCatalog.compute_content_hash(
            mistake_record: mistake,
            prompt_version: card.prompt_version
          )
          if card.content_hash != new_hash
            ActiveRecord::Base.transaction(requires_new: true) do
              locked = MistakeGuideCard.lock.find(card.id)
              next if locked.published?

              locked.update!(content_hash: new_hash, cache_eligible: false)
            end
          end
          return MistakeGuideCard.find(card.id)
        end

        enqueue_for_top_weak!(mistakes: mistake, actor: actor, as_of: as_of).first
      rescue StandardError => e
        Rails.logger.warn(
          "[Mistakes::SocraticGuideService] handle_mistake_updated! skipped for mistake_id=#{mistake&.id}: #{e.class}: #{e.message}"
        )
        nil
      end

      # Auto-trigger whitelist #2: called after PracticeSheet creation/retry for selected mistakes
      # lacking a ready/published/in-flight/manually-edited guide card.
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

      # --- Asynchronous Solid Queue Execution Seam ---

      # Executed asynchronously by Mistakes::GenerateGuideCardJob via Ai::AsyncTaskRunner.
      # Guarantees in-care guards, PII-scrubbed same-brand cache reuse, 15s AI timeout,
      # and deterministic 3-step template fallback without clobbering manual edits.
      def execute!(guide_card_id:, bypass_cache: false)
        started_monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

        Ai::AsyncTaskRunner.run(
          model_class: MistakeGuideCard,
          record_id: guide_card_id,
          claim_from_status: MistakeGuideCard::STATUS_QUEUED,
          expected_status: MistakeGuideCard::STATUS_GENERATING,
          includes: [ :created_by_user, :updated_by_user, :mistake_record ],
          preload_student_context: true,
          require_in_care: true,
          on_not_in_care: ->(locked, _prep) {
            locked.apply_fallback!(
              template: PromptCatalog.fallback_template_for(locked.mistake_record),
              reason: MistakeGuideCard::FALLBACK_REASON_STUDENT_NOT_IN_CARE,
              duration_ms: elapsed_ms(started_monotonic),
              preserve_existing: true
            )
          },
          log_tag: "Mistakes::SocraticGuideService",
          before_ai: ->(card) {
            student = card.student
            mistake = card.mistake_record
            if mistake.nil?
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                locked.apply_fallback!(
                  template: PromptCatalog.fallback_template_for(nil),
                  reason: MistakeGuideCard::FALLBACK_REASON_STUDENT_NOT_IN_CARE,
                  duration_ms: elapsed_ms(started_monotonic),
                  preserve_existing: true
                )
              end
            end

            content_hash = PromptCatalog.compute_content_hash(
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

            prompt_bundle = PromptCatalog.build_scrubbed_prompt_bundle(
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
          ai_call: ->(card, prep) {
            bundle = prep[:prompt_bundle]
            AiGateway.compose_educational_content(
              task: :socratic_guide_card,
              system_prompt: bundle[:system_prompt],
              prompt: bundle[:prompt],
              context: bundle[:context],
              student: card.student,
              neutral_student: true,
              response_format: :json
            )
          },
          parse_result: ->(card, ai_result, _prep) {
            PromptCatalog.parse_and_validate_ai_output!(ai_result, student: card.student)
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
            hash = prep&.dig(:content_hash) || PromptCatalog.compute_content_hash(
              mistake_record: mistake,
              prompt_version: locked.prompt_version
            )
            locked.apply_fallback!(
              template: PromptCatalog.fallback_template_for(mistake),
              reason: resolve_fallback_reason(failure_kind: failure_kind, error: error),
              duration_ms: elapsed_ms(started_monotonic),
              content_hash: hash,
              preserve_existing: locked.manually_edited?
            )
          }
        )
      end

      private

      def enqueue_for_mistake!(mistake_record:, trigger_source:, actor: nil, bypass_cache: false)
        prompt_version = MistakeGuideCard::DEFAULT_PROMPT_VERSION
        hash = PromptCatalog.compute_content_hash(
          mistake_record: mistake_record,
          prompt_version: prompt_version
        )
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

      def resolve_published_via!(source)
        case source
        when DailyReport then MistakeGuideCard::PUBLISHED_VIA_DAILY_REPORT
        when PracticeSheet then MistakeGuideCard::PUBLISHED_VIA_PRACTICE_SHEET
        else
          raise ArgumentError, "Unsupported release source: #{source.class}"
        end
      end

      def normalize_guide_attributes(raw)
        hash = raw.respond_to?(:to_h) ? raw.to_h : {}
        hash.symbolize_keys.slice(*MistakeGuideCard::TEXT_FIELDS)
      end

      def prepare_bundle_edits!(student:, actor:, raw_edits:, allowed_target_ids: nil)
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
          if parsed_id <= 0
            raise DomainError.new(code: "invalid_guide_card_edits", message: "讲题卡微调项缺少有效的错题编号")
          end

          {
            mistake_record_id: parsed_id,
            attrs: raw.slice("step1_focus", "step2_hint", "step3_mini_check", "folded_answer").symbolize_keys
          }
        rescue ArgumentError, TypeError
          raise DomainError.new(code: "invalid_guide_card_edits", message: "讲题卡微调项缺少有效的错题编号")
        end

        ids = normalized_entries.map { |entry| entry[:mistake_record_id] }.uniq
        if !allowed_target_ids.nil? && (ids - allowed_target_ids).any?
          raise DomainError.new(
            code: "invalid_mistake_selection",
            message: "微调的讲题卡未包含在本次打包放行列表中"
          )
        end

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
          card.assert_editable!
          extracted = card.merged_guide_texts(entry[:attrs])
          MistakeGuideCard.validate_guide_texts!(**extracted)

          texts_to_moderate.concat(extracted.values)
          prepared[entry[:mistake_record_id]] = extracted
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

      def resolve_fallback_reason(failure_kind:, error:)
        return MistakeGuideCard::FALLBACK_REASON_AI_TIMEOUT if failure_kind == :timeout
        return MistakeGuideCard::FALLBACK_REASON_CONTENT_SAFETY if failure_kind == :content_safety
        return MistakeGuideCard::FALLBACK_REASON_INVALID_RESPONSE if error.is_a?(AiGateway::InvalidResponseError)

        MistakeGuideCard::FALLBACK_REASON_AI_ERROR
      end

      def elapsed_ms(started_monotonic)
        ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_monotonic) * 1000).round
      end
    end
  end
end
