module PracticeSheets
  # Deep domain module owning PracticeSheet creation, async AI variant-question generation,
  # private A4 PDF rendering/storage, retry, and atomic batch mastery transitions.
  class Generator
    IN_CARE_REQUIRED_MESSAGE = "该学员当前未处于在托状态，暂不可生成或验收巩固练习卷"

    class << self
      def index(access:, student_id:)
        student = access.load_staff_student!(student_id)
        today = Date.current
        sheets = student.practice_sheets.with_associations.recent_first.limit(20).to_a

        all_mistake_ids = sheets.flat_map { |s| Array(s.source_mistake_ids).map(&:to_i) }.uniq
        mistakes_by_id = MistakeRecord
          .includes(mistake_guide_card: [ :updated_by_user, :approved_by_user ])
          .where(student_id: student.id, id: all_mistake_ids)
          .index_by(&:id)
        latest_batches_by_sheet = MistakeReviewBatch
          .where(practice_sheet_id: sheets.map(&:id))
          .includes(:operator_user)
          .recent_first
          .each_with_object({}) { |batch, map| map[batch.practice_sheet_id] ||= batch }

        {
          student: Students::Serializer.brief(student, today: today, include_contact_phone: true),
          review_queue: Mistakes::ReviewQueueService.student_queue_summary(student: student, today: today),
          practice_sheets: sheets.map do |sheet|
            linked = Array(sheet.source_mistake_ids).filter_map { |mid| mistakes_by_id[mid.to_i] }
            PracticeSheets::Serializers.practice_sheet(
              sheet,
              source_mistakes: linked,
              today: today,
              latest_review_batch: latest_batches_by_sheet[sheet.id]
            )
          end
        }
      end

      def show(access:, student_id:, sheet_id:)
        student = access.load_staff_student!(student_id)
        sheet = student.practice_sheets.with_associations.find(sheet_id)
        latest_batch = sheet.mistake_review_batches.includes(:operator_user).recent_first.first

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          practice_sheet: PracticeSheets::Serializers.practice_sheet(
            sheet,
            source_mistakes: load_source_mistakes(sheet),
            latest_review_batch: latest_batch
          )
        }
      end

      def create_and_enqueue!(
        access:,
        actor:,
        student_id:,
        mistake_ids: nil,
        question_count: nil,
        practice_date: Date.current,
        use_review_queue_defaults: false
      )
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: IN_CARE_REQUIRED_MESSAGE
        )

        normalized_ids = normalize_and_validate_mistake_ids!(
          student: student,
          raw_ids: mistake_ids,
          practice_date: practice_date,
          use_review_queue_defaults: use_review_queue_defaults
        )
        resolved_count = normalize_and_validate_question_count!(question_count)

        title = "#{student.nickname}（#{student.grade}年级）巩固练习卷 · #{practice_date.strftime('%m-%d')}"
        sheet = PracticeSheet.create!(
          campus_id: student.campus_id,
          student_id: student.id,
          created_by_user: actor,
          title: title,
          practice_date: practice_date,
          question_count: resolved_count,
          status: PracticeSheet::STATUS_QUEUED,
          source_mistake_ids: normalized_ids
        )

        PracticeSheets::GenerateJob.perform_later(practice_sheet_id: sheet.id)
        Mistakes::SocraticGuideService.enqueue_for_practice_sheet!(
          practice_sheet: sheet,
          actor: actor
        )
        reloaded = PracticeSheet.with_associations.find(sheet.id)
        {
          practice_sheet: PracticeSheets::Serializers.practice_sheet(
            reloaded,
            source_mistakes: load_source_mistakes(reloaded),
            today: practice_date
          )
        }
      end

      def retry!(access:, actor:, student_id:, sheet_id:)
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: IN_CARE_REQUIRED_MESSAGE
        )

        sheet = student.practice_sheets.find(sheet_id)
        unless sheet.can_retry?
          raise DomainError.new(
            code: "sheet_not_retryable",
            message: "该巩固练习卷已生成或正在生成中，无需重复重试"
          )
        end

        sheet.update!(
          status: PracticeSheet::STATUS_QUEUED,
          error_code: nil,
          error_message: nil,
          completed_at: nil,
          created_by_user: actor
        )

        PracticeSheets::GenerateJob.perform_later(practice_sheet_id: sheet.id)
        Mistakes::SocraticGuideService.enqueue_for_practice_sheet!(
          practice_sheet: sheet,
          actor: actor
        )
        reloaded = PracticeSheet.with_associations.find(sheet.id)
        {
          practice_sheet: PracticeSheets::Serializers.practice_sheet(
            reloaded,
            source_mistakes: load_source_mistakes(reloaded)
          )
        }
      end

      # Atomically marks ALL MistakeRecords associated with a ready PracticeSheet as `mastered` (巩固已通关).
      def batch_master!(access:, actor:, student_id:, sheet_id:)
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: IN_CARE_REQUIRED_MESSAGE,
          today: Date.current
        )

        sheet = student.practice_sheets.find(sheet_id)
        unless sheet.ready?
          raise DomainError.new(
            code: "sheet_not_ready",
            message: "仅已完成生成的巩固练习卷支持一键批量标为已通关"
          )
        end

        now = Time.current
        updated_records = []
        ActiveRecord::Base.transaction do
          locked_sheet = PracticeSheet.lock.find(sheet.id)
          updated_records = Mistakes::Book.batch_master_in_transaction!(
            student: student,
            mistake_ids: locked_sheet.source_mistake_ids,
            actor: actor,
            now: now
          )
          locked_sheet.update!(mastered_at: now, mastered_by_user: actor)
        end

        reloaded_sheet = PracticeSheet.with_associations.find(sheet.id)
        reloaded_mistakes = MistakeRecord.with_associations.where(id: updated_records.map(&:id)).order(:id)

        {
          practice_sheet: PracticeSheets::Serializers.practice_sheet(reloaded_sheet, source_mistakes: reloaded_mistakes),
          mastered_count: reloaded_mistakes.size,
          updated_mistakes: reloaded_mistakes.map { |m| Mistakes::Serializers.mistake(m) }
        }
      end

      # Explicit human-in-the-loop gate confirming & publishing a ready PracticeSheet along with
      # its linked Socratic Guide Cards (`published_via: practice_sheet`) in a single atomic transaction
      # and emitting at most 1 consolidated WeChat Service Account notification.
      def confirm_publish!(access:, actor:, student_id:, sheet_id:, guide_card_mistake_ids: nil, guide_card_edits: nil)
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: IN_CARE_REQUIRED_MESSAGE,
          today: Date.current
        )

        sheet = student.practice_sheets.find(sheet_id)
        unless sheet.ready?
          raise DomainError.new(
            code: "sheet_not_ready",
            message: "仅已完成生成的巩固练习卷支持确认下发并放行讲题卡"
          )
        end

        prepared_edits = Mistakes::SocraticGuideService.prepare_bundled_edits!(
          student: student,
          actor: actor,
          raw_edits: guide_card_edits
        )

        now = Time.current
        published_cards = []
        should_notify = false

        ActiveRecord::Base.transaction do
          locked_sheet = PracticeSheet.lock.find(sheet.id)
          unless locked_sheet.ready?
            raise DomainError.new(
              code: "sheet_not_ready",
              message: "仅已完成生成的巩固练习卷支持确认下发并放行讲题卡"
            )
          end

          sheet_source_ids = Array(locked_sheet.source_mistake_ids).map(&:to_i).uniq
          target_mistake_ids =
            if guide_card_mistake_ids.nil?
              sheet_source_ids
            else
              explicit = Array(guide_card_mistake_ids).map(&:to_i).select(&:positive?).uniq
              if (explicit - sheet_source_ids).any?
                raise DomainError.new(
                  code: "invalid_mistake_selection",
                  message: "打包放行的错题必须属于当前巩固练习卷"
                )
              end
              explicit
            end

          if (prepared_edits.keys - target_mistake_ids).any?
            raise DomainError.new(
              code: "invalid_mistake_selection",
              message: "微调的讲题卡未包含在本次打包放行列表中"
            )
          end

          published_cards = Mistakes::SocraticGuideService.publish_bundled_in_transaction!(
            student: student,
            mistake_ids: target_mistake_ids,
            actor: actor,
            published_via: MistakeGuideCard::PUBLISHED_VIA_PRACTICE_SHEET,
            prepared_edits: prepared_edits,
            now: now
          )

          was_published = locked_sheet.published?
          unless was_published
            locked_sheet.update!(published_at: now, published_by_user: actor)
            should_notify = true
          end
        end

        if should_notify
          PracticeSheets::SendNotificationJob.perform_later(practice_sheet_id: sheet.id)
        end

        reloaded_sheet = PracticeSheet.with_associations.find(sheet.id)
        latest_batch = reloaded_sheet.mistake_review_batches.includes(:operator_user).recent_first.first
        {
          practice_sheet: PracticeSheets::Serializers.practice_sheet(
            reloaded_sheet,
            source_mistakes: load_source_mistakes(reloaded_sheet),
            latest_review_batch: latest_batch
          ),
          published_guide_card_count: published_cards.size
        }
      end

      # Executed asynchronously by PracticeSheets::GenerateJob under Solid Queue via Ai::AsyncTaskRunner.
      def execute!(practice_sheet_id:)
        Ai::AsyncTaskRunner.run(
          model_class: PracticeSheet,
          record_id: practice_sheet_id,
          claim_from_status: PracticeSheet::STATUS_QUEUED,
          expected_status: PracticeSheet::STATUS_GENERATING,
          includes: [ :created_by_user, { student: [ :campus, :school_class, :bound_parents, { care_group: :lead_tutor_user } ] } ],
          log_tag: "PracticeSheets::Generator",
          before_ai: ->(sheet) {
            unless sheet.student&.in_care_on?(today: Date.current)
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                write_failed!(locked, code: "student_not_in_care", message: IN_CARE_REQUIRED_MESSAGE)
              end
            end

            source_mistakes = load_source_mistakes(sheet)
            if source_mistakes.empty?
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                write_failed!(locked, code: "missing_source_mistakes", message: "关联的错题记录已不存在，请重新勾选错题生成巩固练习卷。")
              end
            end
            source_mistakes
          },
          ai_call: ->(sheet, source_mistakes) {
            student = sheet.student
            AiGateway.compose_educational_content(
              task: :practice_sheet_variants,
              prompt: build_variant_prompt(student: student, source_mistakes: source_mistakes, question_count: sheet.question_count),
              context: {
                student_nickname: Privacy::MinorTextScrubber.safe_ai_student_label(student),
                grade: student.grade,
                question_count: sheet.question_count,
                source_mistakes: source_mistakes.map do |m|
                  {
                    id: m.id,
                    subject: m.subject,
                    knowledge_tags: Array(m.knowledge_tags).map { |t| Privacy::MinorTextScrubber.scrub_for_ai(t, student: student) },
                    question_summary: Privacy::MinorTextScrubber.scrub_for_ai(m.question_summary, student: student),
                    cause_diagnosis: Privacy::MinorTextScrubber.scrub_for_ai(m.cause_diagnosis, student: student)
                  }
                end
              },
              response_format: :json
            )
          },
          parse_result: ->(sheet, ai_result, source_mistakes) {
            parsed_questions = parse_variant_questions(ai_result, expected_count: sheet.question_count, source_mistakes: source_mistakes)
            if parsed_questions.size < sheet.question_count
              raise AiGateway::InvalidResponseError, "AI 返回的有效同类变式题数量不足 #{sheet.question_count} 道，请点击重试"
            end
            parsed_questions
          },
          moderate_texts: ->(_sheet, parsed_questions, _source_mistakes) {
            parsed_questions.flat_map { |q| [ q[:knowledge_tag], q[:prompt], q[:answer], q[:explanation] ] }
          },
          moderation_context: ->(sheet, _source_mistakes) {
            {
              user: sheet.created_by_user,
              student: sheet.student,
              campus_id: sheet.campus_id
            }
          },
          after_moderation: ->(sheet, parsed_questions, _source_mistakes) {
            PracticeSheets::PdfRenderer.render(
              practice_sheet: sheet,
              student: sheet.student,
              questions: parsed_questions
            )
          },
          on_commit: ->(locked, parsed_questions, pdf_bytes, _source_mistakes) {
            student = locked.student
            asset = Media::PrivateMediaUploader.store_generated!(
              owner_user: locked.created_by_user,
              student: student,
              campus_id: student.campus_id,
              category: "practice_sheet",
              bytes: pdf_bytes,
              filename: "banduxue_practice_sheet_#{locked.id}_#{locked.practice_date.iso8601}.pdf",
              content_type: "application/pdf"
            )

            locked.update!(
              status: PracticeSheet::STATUS_READY,
              questions: parsed_questions,
              pdf_media_asset: asset,
              error_code: nil,
              error_message: nil,
              completed_at: Time.current
            )
          },
          on_failure: ->(locked, failure_kind, error, _source_mistakes) {
            code, message = generation_failure_for(failure_kind: failure_kind, error: error)
            write_failed!(locked, code: code, message: message)
          }
        )
      end

      private

      def generation_failure_for(failure_kind:, error:)
        case failure_kind
        when :timeout
          [ "ai_timeout", "AI 生成同类变式题超过 #{AiGateway.timeout_seconds} 秒超时，请点击“一键重试生成”。" ]
        when :content_safety
          [ "content_safety", "#{error.message}，请重新发起变式题生成。" ]
        else
          [ "generation_failed", "巩固练习卷生成或 A4 PDF 排版失败，请点击“一键重试生成”。" ]
        end
      end

      def write_failed!(locked, code:, message:)
        locked.update!(
          status: PracticeSheet::STATUS_FAILED,
          error_code: code.to_s.slice(0, 40),
          error_message: message.to_s.slice(0, 200),
          completed_at: Time.current
        )
      end

      # Preserves the exact prioritized source_mistake_ids ordering (due/overdue review items first).
      def load_source_mistakes(sheet)
        ids = Array(sheet.source_mistake_ids).map(&:to_i)
        by_id = MistakeRecord
          .includes(mistake_guide_card: [ :updated_by_user, :approved_by_user ])
          .where(student_id: sheet.student_id, id: ids)
          .index_by(&:id)
        ids.filter_map { |mid| by_id[mid] }
      end

      def normalize_and_validate_mistake_ids!(student:, raw_ids:, practice_date: Date.current, use_review_queue_defaults: false)
        explicit_ids = PracticeSheet.normalize_mistake_ids(raw_ids)

        if use_review_queue_defaults
          # Validate any explicitly added mistakes before merging with due review defaults.
          validate_selectable_student_mistakes!(student: student, ids: explicit_ids) if explicit_ids.any?

          due_ids = Mistakes::ReviewQueueService
            .due_mistakes_for_student(student: student, today: practice_date)
            .map(&:id)
          merged_ids = (due_ids + explicit_ids).uniq.first(PracticeSheet::MAX_MISTAKES)

          if merged_ids.size < PracticeSheet::MIN_MISTAKES
            raise DomainError.new(
              code: "invalid_mistake_selection",
              message: "当前暂无到期复测错题，请先勾选 #{PracticeSheet::MIN_MISTAKES} 至 #{PracticeSheet::MAX_MISTAKES} 条错题记录生成巩固练习卷"
            )
          end

          return merged_ids
        end

        if explicit_ids.size < PracticeSheet::MIN_MISTAKES || explicit_ids.size > PracticeSheet::MAX_MISTAKES
          raise DomainError.new(
            code: "invalid_mistake_selection",
            message: "请勾选 #{PracticeSheet::MIN_MISTAKES} 至 #{PracticeSheet::MAX_MISTAKES} 条错题记录生成巩固练习卷"
          )
        end

        records = validate_selectable_student_mistakes!(student: student, ids: explicit_ids)
        prioritize_due_review_ids(ids: explicit_ids, records: records, today: practice_date)
      end

      def validate_selectable_student_mistakes!(student:, ids:)
        records = student.mistake_records.where(id: ids).to_a
        if records.size != ids.size
          raise DomainError.new(
            code: "invalid_mistake_selection",
            message: "所选错题记录不存在或不属于当前学员，请刷新错题本后重新勾选"
          )
        end

        if records.any? { |rec| !PracticeSheet::SELECTABLE_MISTAKE_STATUSES.include?(rec.status) }
          raise DomainError.new(
            code: "invalid_mistake_selection",
            message: "仅支持勾选“待订正”或“当场已订正”的薄弱错题记录生成巩固练习卷"
          )
        end

        records
      end

      # Pins due/overdue review mistakes to the front (oldest next_review_on first)
      # while preserving exact caller ordering for non-due mistakes.
      def prioritize_due_review_ids(ids:, records:, today:)
        by_id = records.index_by(&:id)
        due_records = ids.filter_map { |mid| rec = by_id[mid]; rec if rec&.review_due?(today) }
        return ids if due_records.empty?

        sorted_due_ids = due_records
          .sort_by(&:due_review_sort_key)
          .map(&:id)
        remaining_ids = ids - sorted_due_ids
        sorted_due_ids + remaining_ids
      end

      def normalize_and_validate_question_count!(raw_count)
        return PracticeSheet::DEFAULT_QUESTION_COUNT if raw_count.nil? || raw_count.to_s.strip.empty?

        parsed = raw_count.is_a?(Integer) ? raw_count : Integer(raw_count.to_s.strip, 10)
        unless parsed.between?(PracticeSheet::MIN_QUESTION_COUNT, PracticeSheet::MAX_QUESTION_COUNT)
          raise DomainError.new(
            code: "invalid_question_count",
            message: "巩固练习卷出题数量须在 #{PracticeSheet::MIN_QUESTION_COUNT} 至 #{PracticeSheet::MAX_QUESTION_COUNT} 道之间"
          )
        end
        parsed
      rescue ArgumentError, TypeError
        raise DomainError.new(
          code: "invalid_question_count",
          message: "巩固练习卷出题数量须为 #{PracticeSheet::MIN_QUESTION_COUNT} 至 #{PracticeSheet::MAX_QUESTION_COUNT} 的整数"
        )
      end

      def parse_variant_questions(ai_result, expected_count:, source_mistakes:)
        data = ai_result.is_a?(Hash) ? (ai_result[:data] || ai_result["data"] || {}) : {}
        raw_list = data[:questions] || data["questions"] || []
        return [] unless raw_list.is_a?(Array)

        valid_entries = raw_list.filter_map do |entry|
          next unless entry.is_a?(Hash)

          raw = entry.transform_keys(&:to_s)
          prompt = (raw["prompt"] || raw["question"]).to_s.strip.slice(0, 500)
          answer = raw["answer"].to_s.strip.slice(0, 300)
          next if prompt.empty? || answer.empty?

          raw.merge("prompt" => prompt, "answer" => answer)
        end

        valid_entries.first(expected_count).each_with_index.map do |raw, idx|
          fallback_source = source_mistakes[idx % source_mistakes.size]
          subject = MistakeRecord.normalize_subject(raw["subject"]) || fallback_source.subject
          tag = raw["knowledge_tag"].to_s.strip.slice(0, 40)
          tag = Array(fallback_source.knowledge_tags).last.presence || "#{fallback_source.grade}年级#{subject}" if tag.empty?
          explanation = raw["explanation"].to_s.strip.slice(0, 400)
          explanation = "请结合原错题知识点核对关键步骤。" if explanation.empty?

          {
            index: idx + 1,
            subject: subject,
            knowledge_tag: tag,
            prompt: raw["prompt"],
            answer: raw["answer"],
            explanation: explanation,
            source_mistake_id: (raw["source_mistake_id"] || fallback_source.id).to_i
          }
        end
      end

      def build_variant_prompt(student:, source_mistakes:, question_count:)
        mistake_lines = source_mistakes.map.with_index(1) do |m, idx|
          summary = Privacy::MinorTextScrubber.scrub_for_ai(m.question_summary, student: student)
          cause = Privacy::MinorTextScrubber.scrub_for_ai(m.cause_diagnosis, student: student)
          tags = Array(m.knowledge_tags).map { |t| Privacy::MinorTextScrubber.scrub_for_ai(t, student: student) }
          "#{idx}. [#{m.subject}] 知识点：#{tags.join('、')} | 题干：#{summary} | 错因：#{cause}"
        end.join("\n")

        memory_context = Memory::LearningMemoryService.prompt_context_for(student)

        raw_prompt = <<~PROMPT.strip
          你是伴读学小学晚托（1-6年级）错题巩固教研助教。请围绕以下#{student.grade}年级学员的错题记录，生成恰好 #{question_count} 道同知识点、更换数值或情景的同类变式巩固题（附准确参考答案与简明解题解析）。
          严格返回 JSON 对象：
          {"questions":[{"index":1,"subject":"语文|数学|英语","knowledge_tag":"具体知识点","prompt":"题干内容（算式请使用 × ÷ = + - 等清晰符号）","answer":"标准参考答案","explanation":"给辅导老师的批改解析"}]}
          学员原错题列表：
          #{mistake_lines}
          严禁包含任何营销广告或学科培训推广文案。
        PROMPT

        combined = memory_context.present? ? "#{raw_prompt}\n\n#{memory_context}" : raw_prompt
        Privacy::MinorTextScrubber.scrub_for_ai(combined, student: student)
      end
    end
  end
end
