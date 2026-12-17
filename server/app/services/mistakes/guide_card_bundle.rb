module Mistakes
  # Single deep module owning the bundled human-gate release lifecycle for
  # Spoiler-Free Socratic Guide Cards across DailyReport and PracticeSheet channels:
  # - Single authoritative DailyReport <-> MistakeGuideCard linkage rule
  # - Pre-transaction validation & WeChat content moderation of inline edits (Plan)
  # - Strict in-transaction target-set verification (no silent union bypasses) & atomic lock/publish
  # - Precomputed published card counts so serializers remain pure zero-SQL projections
  class GuideCardBundle
    # Immutable release plan bridging pre-transaction moderation and in-transaction locking.
    class Plan
      attr_reader :student, :actor, :published_via, :raw_mistake_ids, :prepared_edits

      def initialize(student:, actor:, published_via:, raw_mistake_ids:, prepared_edits:)
        @student = student
        @actor = actor
        @published_via = published_via
        @raw_mistake_ids = raw_mistake_ids
        @prepared_edits = prepared_edits.freeze
      end

      # Resolves linked DailyReport mistake targets inside the confirm_send! transaction,
      # enforces strict target consistency for any inline edits, and locks cards to `published`.
      def commit_for_daily_report!(report:, report_date:, now: Time.current)
        target_ids =
          if raw_mistake_ids.nil?
            GuideCardBundle.daily_report_linked_mistakes(
              student: student,
              report: report,
              report_date: report_date
            ).pluck(:id)
          else
            explicit_ids = normalize_ids(raw_mistake_ids)
            if explicit_ids.any? && student.mistake_records.where(id: explicit_ids).count != explicit_ids.size
              raise DomainError.new(
                code: "invalid_mistake_selection",
                message: "打包放行包含不属于当前学员的错题记录"
              )
            end
            explicit_ids
          end

        assert_edits_within_targets!(target_ids)
        lock_and_publish!(target_ids: target_ids, now: now)
      end

      # Resolves PracticeSheet source mistakes inside the confirm_publish! transaction,
      # enforces strict target consistency for any inline edits, and locks cards to `published`.
      def commit_for_practice_sheet!(practice_sheet:, now: Time.current)
        sheet_source_ids = normalize_ids(practice_sheet.source_mistake_ids)
        target_ids =
          if raw_mistake_ids.nil?
            sheet_source_ids
          else
            explicit_ids = normalize_ids(raw_mistake_ids)
            if (explicit_ids - sheet_source_ids).any?
              raise DomainError.new(
                code: "invalid_mistake_selection",
                message: "打包放行的错题必须属于当前巩固练习卷"
              )
            end
            explicit_ids
          end

        assert_edits_within_targets!(target_ids)
        lock_and_publish!(target_ids: target_ids, now: now)
      end

      private

      def normalize_ids(raw)
        Array(raw).map(&:to_i).select(&:positive?).uniq
      end

      def assert_edits_within_targets!(target_ids)
        return if (prepared_edits.keys - target_ids).empty?

        raise DomainError.new(
          code: "invalid_mistake_selection",
          message: "微调的讲题卡未包含在本次打包放行列表中"
        )
      end

      def lock_and_publish!(target_ids:, now:)
        return [] if target_ids.empty?

        cards = MistakeGuideCard
          .includes(:mistake_record)
          .where(student_id: student.id, mistake_record_id: target_ids)
          .order(:id)
          .lock
          .to_a

        published_cards = []
        cards.each do |card|
          next if card.published?

          edit_attrs = prepared_edits[card.mistake_record_id]
          template = nil
          fallback_needed = false

          extracted = Mistakes::SocraticGuideService.extract_guide_texts(edit_attrs || {}, fallback_card: card)
          step1 = extracted[:step1_focus]
          step2 = extracted[:step2_hint]
          step3 = extracted[:step3_mini_check]
          answer = extracted[:folded_answer]

          # Fill deterministic 3-step fallback if any still-queued/generating card was confirmed early.
          if step1.empty? || step2.empty? || step3.empty? || answer.empty?
            template ||= Mistakes::SocraticGuideService.fallback_template_for(card.mistake_record)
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
            published_via: published_via
          }

          if edit_attrs.present?
            update_attrs[:manually_edited] = true
            update_attrs[:cache_eligible] = false
            update_attrs[:fallback_reason] = nil
            update_attrs[:updated_by_user] = actor
          elsif fallback_needed
            update_attrs[:cache_eligible] = false
            update_attrs[:fallback_reason] = card.fallback_reason.presence || MistakeGuideCard::FALLBACK_REASON_AI_TIMEOUT
            update_attrs[:generated_at] = card.generated_at || now
          end

          card.update!(update_attrs)
          published_cards << card
        end

        published_cards
      end
    end

    class << self
      # Authoritative scope of MistakeRecords with guide cards linked to a student's DailyReport.
      def daily_report_linked_mistakes(student:, report:, report_date:)
        apply_daily_report_linkage(
          student.mistake_records.joins(:mistake_guide_card),
          report_id: report&.id,
          report_date: report_date
        )
      end

      # Staff DailyReport drawer previews for bundled review before confirm_send!.
      def daily_report_previews(student:, report:, report_date:)
        daily_report_linked_mistakes(student: student, report: report, report_date: report_date)
          .includes(:mistake_guide_card, mistake_guide_card: [ :updated_by_user, :approved_by_user ])
          .order(:id)
          .map do |mistake|
            {
              mistake_id: mistake.id,
              subject: mistake.subject,
              question_summary: mistake.question_summary,
              knowledge_tags: Array(mistake.knowledge_tags),
              guide_card: Mistakes::Serializers.guide_card(mistake.mistake_guide_card, audience: :staff)
            }
          end
      end

      # Precomputed count of published guide cards linked to a DailyReport so serializers stay SQL-free.
      def published_count_for_daily_report(report)
        return 0 if report.nil?

        apply_daily_report_linkage(
          MistakeGuideCard.published.joins(:mistake_record).where(student_id: report.student_id),
          report_id: report.id,
          report_date: report.report_date
        ).distinct.count
      end

      # Validates & WeChat-moderates inline bundled edits BEFORE opening any DB transaction.
      def prepare(student:, actor:, published_via:, raw_mistake_ids: nil, raw_edits: nil)
        via = published_via.to_s
        unless MistakeGuideCard::PUBLISHED_VIAS.include?(via)
          raise ArgumentError, "Unsupported published_via: #{published_via}"
        end

        prepared_edits = prepare_edits!(student: student, actor: actor, raw_edits: raw_edits)

        Plan.new(
          student: student,
          actor: actor,
          published_via: via,
          raw_mistake_ids: raw_mistake_ids,
          prepared_edits: prepared_edits
        )
      end

      private

      def apply_daily_report_linkage(scope, report_id:, report_date:)
        if report_id.present?
          scope.where("mistake_records.daily_report_id = ? OR mistake_records.recorded_date = ?", report_id, report_date)
        else
          scope.where(mistake_records: { recorded_date: report_date })
        end
      end

      def prepare_edits!(student:, actor:, raw_edits:)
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
          Mistakes::SocraticGuideService.ensure_card_editable!(card)
          extracted = Mistakes::SocraticGuideService.extract_guide_texts(entry[:attrs], fallback_card: card)
          Mistakes::SocraticGuideService.validate_guide_card_texts!(**extracted)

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
    end
  end
end
