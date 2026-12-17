module Mistakes
  # Deep domain module owning asynchronous multi-mistake AI vision extraction from
  # either DailyReport photos (contains_mistake: true) or standalone Mistake Book uploads.
  class Extractor
    MAX_EXTRACTED_PER_PHOTO = 10

    class << self
      # Idempotently enqueues AI vision extraction for a DailyReportPhoto marked `contains_mistake: true`.
      def enqueue_from_daily_report_photo!(daily_report_photo:, actor:)
        return nil unless daily_report_photo.contains_mistake?

        report = daily_report_photo.daily_report
        existing = MistakeExtraction.find_by(daily_report_photo_id: daily_report_photo.id)
        if existing.present?
          return existing unless existing.can_retry?

          return requeue_and_enqueue!(extraction: existing, actor: actor)
        end

        extraction =
          begin
            ActiveRecord::Base.transaction(requires_new: true) do
              MistakeExtraction.create!(
                campus_id: report.campus_id,
                student_id: report.student_id,
                media_asset_id: daily_report_photo.media_asset_id,
                daily_report_id: report.id,
                daily_report_photo_id: daily_report_photo.id,
                recorded_date: report.report_date,
                status: MistakeExtraction::STATUS_QUEUED,
                requested_by_user: actor
              )
            end
          rescue ActiveRecord::RecordNotUnique
            return MistakeExtraction.find_by!(daily_report_photo_id: daily_report_photo.id)
          end

        Mistakes::ExtractFromPhotoJob.perform_later(extraction_id: extraction.id)
        extraction.reload
      end

      # Standalone mistake photo upload on the Tutor Mistake Book tab.
      def upload_and_enqueue!(access:, actor:, student_id:, uploaded_file:, recorded_date: Date.current)
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: Mistakes::Book::IN_CARE_REQUIRED_MESSAGE
        )
        if uploaded_file.blank?
          raise DomainError.new(code: "missing_file", message: "请先拍摄或选择包含错题的作业照片")
        end

        asset = Media::PrivateMediaUploader.call(
          user: actor,
          access: access,
          uploaded_file: uploaded_file,
          category: "mistake",
          student_id: student.id
        )

        extraction = MistakeExtraction.create!(
          campus_id: student.campus_id,
          student_id: student.id,
          media_asset: asset,
          recorded_date: recorded_date,
          status: MistakeExtraction::STATUS_QUEUED,
          requested_by_user: actor
        )

        Mistakes::ExtractFromPhotoJob.perform_later(extraction_id: extraction.id)
        build_extraction_response(extraction.id)
      end

      # Retries a failed or empty AI vision extraction against the same private photo.
      def retry!(access:, actor:, student_id:, extraction_id:)
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: Mistakes::Book::IN_CARE_REQUIRED_MESSAGE
        )

        extraction = student.mistake_extractions.find(extraction_id)
        unless extraction.can_retry?
          raise DomainError.new(
            code: "extraction_not_retryable",
            message: "当前识别任务已入库或正在识别中，无需重复重试"
          )
        end

        requeue_and_enqueue!(extraction: extraction, actor: actor)
        build_extraction_response(extraction.id)
      end

      # Executed by Mistakes::ExtractFromPhotoJob under Solid Queue via Ai::AsyncTaskRunner.
      def execute!(extraction_id:)
        committed_records = []
        committed_student = nil
        committed_actor = nil
        committed_at = nil

        outcome = Ai::AsyncTaskRunner.run(
          model_class: MistakeExtraction,
          record_id: extraction_id,
          claim_from_status: MistakeExtraction::STATUS_QUEUED,
          expected_status: MistakeExtraction::STATUS_PROCESSING,
          includes: [ :media_asset, :requested_by_user, { student: { care_group: :lead_tutor_user } } ],
          log_tag: "Mistakes::Extractor",
          before_ai: ->(extraction) {
            unless extraction.student&.in_care_on?(today: Date.current)
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                write_failed!(locked, code: "student_not_in_care", message: Mistakes::Book::IN_CARE_REQUIRED_MESSAGE)
              end
            end

            asset = extraction.media_asset
            unless asset&.file&.attached?
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                write_failed!(locked, code: "missing_media", message: "错题原图不存在或已移除，请重新上传照片。")
              end
            end

            {
              bytes: asset.file.download,
              filename: asset.file.filename.to_s,
              content_type: asset.file.content_type.presence || "image/jpeg"
            }
          },
          ai_call: ->(extraction, image_payload) {
            student = extraction.student
            AiGateway.analyze_study_images(
              task: :extract_mistakes,
              images: [ image_payload ],
              prompt: build_vision_prompt(student: student),
              context: {
                student_nickname: Privacy::MinorTextScrubber.safe_ai_student_label(student),
                grade: student.grade
              }
            )
          },
          parse_result: ->(extraction, raw_result, _prep) {
            normalized = parse_mistakes(raw_result, grade: extraction.student.grade)
            if normalized.empty?
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                locked.update!(
                  status: MistakeExtraction::STATUS_EMPTY,
                  extracted_count: 0,
                  error_code: "no_mistakes_detected",
                  error_message: "未能从照片中切分出有效错题，请点击“一键重试识别”或“基于此照片手动补录”。",
                  completed_at: Time.current
                )
              end
            end
            normalized
          },
          moderate_texts: ->(_extraction, normalized, _prep) {
            normalized.flat_map { |m| [ m[:question_summary], m[:cause_diagnosis], *m[:knowledge_tags] ] }
          },
          moderation_context: ->(extraction, _prep) {
            {
              user: extraction.requested_by_user,
              student: extraction.student,
              campus_id: extraction.campus_id
            }
          },
          on_commit: ->(locked, normalized, _extra, _prep) {
            now = Time.current
            grade = locked.student.grade
            created_records = normalized.map do |item|
              MistakeRecord.create!(
                campus_id: locked.campus_id,
                student_id: locked.student_id,
                daily_report_id: locked.daily_report_id,
                daily_report_photo_id: locked.daily_report_photo_id,
                mistake_extraction_id: locked.id,
                source_media_asset_id: locked.media_asset_id,
                recorded_date: locked.recorded_date,
                grade: grade,
                subject: item[:subject],
                question_summary: item[:question_summary],
                knowledge_tags: item[:knowledge_tags],
                cause_diagnosis: item[:cause_diagnosis],
                status: MistakeRecord::STATUS_PENDING,
                status_updated_at: now,
                status_updated_by_user_id: locked.requested_by_user_id,
                source: MistakeRecord::SOURCE_AI_VISION,
                created_by_user_id: locked.requested_by_user_id,
                updated_by_user_id: locked.requested_by_user_id
              )
            end

            Memory::LearningMemoryService.sync_snapshots_for_mistakes!(
              student: locked.student,
              mistake_records: created_records,
              now: now
            )

            locked.update!(
              status: MistakeExtraction::STATUS_SUCCEEDED,
              extracted_count: normalized.size,
              error_code: nil,
              error_message: nil,
              completed_at: now
            )

            committed_records = created_records
            committed_student = locked.student
            committed_actor = locked.requested_by_user
            committed_at = now
          },
          on_failure: ->(locked, failure_kind, error, _prep) {
            code, message = extraction_failure_for(failure_kind: failure_kind, error: error)
            write_failed!(locked, code: code, message: message)
          }
        )

        if outcome == :committed && committed_records.any?
          Mistakes::SocraticGuideService.enqueue_for_top_weak_mistakes!(
            student: committed_student,
            mistake_records: committed_records,
            actor: committed_actor,
            as_of: committed_at || Time.current
          )
        end

        outcome
      end

      private

      def extraction_failure_for(failure_kind:, error:)
        case failure_kind
        when :timeout
          [ "ai_timeout", "AI 视觉识题超过 #{AiGateway.timeout_seconds} 秒超时，请点击“一键重试识别”或“基于此照片手动补录”。" ]
        when :content_safety
          [ "content_safety", "#{error.message}，请改为基于此照片手动补录规范错题内容。" ]
        else
          [ "ai_error", "AI 视觉识题服务暂时不可用，请点击“一键重试识别”或“基于此照片手动补录”。" ]
        end
      end

      def write_failed!(locked, code:, message:)
        locked.update!(
          status: MistakeExtraction::STATUS_FAILED,
          extracted_count: 0,
          error_code: code.to_s.slice(0, 40),
          error_message: message.to_s.slice(0, 200),
          completed_at: Time.current
        )
      end

      def parse_mistakes(raw_result, grade:)
        raw_list =
          if raw_result.is_a?(Hash)
            raw_result[:mistakes] || raw_result["mistakes"] || raw_result[:items] || raw_result["items"]
          end
        return [] unless raw_list.is_a?(Array)

        raw_list.first(MAX_EXTRACTED_PER_PHOTO).filter_map do |entry|
          next unless entry.is_a?(Hash)

          subject = MistakeRecord.normalize_subject(entry[:subject] || entry["subject"])
          summary = (entry[:question_summary] || entry["question_summary"] || entry[:summary] || entry["summary"]).to_s.strip.slice(0, 600)
          cause = (entry[:cause_diagnosis] || entry["cause_diagnosis"] || entry[:cause] || entry["cause"]).to_s.strip.slice(0, 500)
          tags = MistakeRecord.sanitize_tags(entry[:knowledge_tags] || entry["knowledge_tags"] || entry[:tags] || entry["tags"])

          next if subject.blank? || summary.blank?

          cause = "待辅导老师补充具体错因分析" if cause.blank?
          tags = [ "#{grade}年级#{subject}", "错题待归类" ] if tags.empty?

          {
            subject: subject,
            question_summary: summary,
            knowledge_tags: tags,
            cause_diagnosis: cause
          }
        end
      end

      def build_vision_prompt(student:)
        <<~PROMPT.strip
          你是伴读学小学晚托（1-6年级）错题整理助教。请识别这张#{student.grade}年级学员作业/练习照片中的一道或多道错题（重点关注打叉、圈出或订正痕迹的题目），并按严格 JSON 对象返回：
          {"mistakes":[{"subject":"语文|数学|英语","question_summary":"简明题干与错答摘要","knowledge_tags":["年级学科","具体小学知识点"],"cause_diagnosis":"简洁温和的错因诊断"}]}
          若照片模糊或未发现清晰错题，返回 {"mistakes":[]}。严禁包含任何培训广告或营销文案。
        PROMPT
      end

      def requeue_and_enqueue!(extraction:, actor:)
        extraction.update!(
          status: MistakeExtraction::STATUS_QUEUED,
          error_code: nil,
          error_message: nil,
          completed_at: nil,
          requested_by_user: actor
        )
        Mistakes::ExtractFromPhotoJob.perform_later(extraction_id: extraction.id)
        extraction.reload
      end

      def build_extraction_response(extraction_id)
        reloaded = MistakeExtraction.includes(:media_asset).find(extraction_id)
        created = MistakeRecord.with_associations
          .where(mistake_extraction_id: reloaded.id)
          .order(id: :asc)
          .map { |record| Mistakes::Serializers.mistake(record) }

        {
          extraction: Mistakes::Serializers.extraction(reloaded),
          created_mistakes: created
        }
      end
    end
  end
end
