require "timeout"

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

          existing.update!(
            status: MistakeExtraction::STATUS_QUEUED,
            error_code: nil,
            error_message: nil,
            completed_at: nil,
            requested_by_user: actor
          )
          Mistakes::ExtractFromPhotoJob.perform_later(extraction_id: existing.id)
          return existing.reload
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
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)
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
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

        extraction = student.mistake_extractions.find(extraction_id)
        unless extraction.can_retry?
          raise DomainError.new(
            code: "extraction_not_retryable",
            message: "当前识别任务已入库或正在识别中，无需重复重试"
          )
        end

        extraction.update!(
          status: MistakeExtraction::STATUS_QUEUED,
          error_code: nil,
          error_message: nil,
          completed_at: nil,
          requested_by_user: actor
        )

        Mistakes::ExtractFromPhotoJob.perform_later(extraction_id: extraction.id)
        build_extraction_response(extraction.id)
      end

      # Executed by Mistakes::ExtractFromPhotoJob under Solid Queue.
      def execute!(extraction_id:)
        extraction = claim_for_processing(extraction_id)
        return if extraction.nil?

        student = extraction.student
        asset = extraction.media_asset
        unless asset&.file&.attached?
          mark_failed!(extraction.id, code: "missing_media", message: "错题原图不存在或已移除，请重新上传照片。")
          return
        end

        raw_result = Timeout.timeout(AiGateway.timeout_seconds, AiGateway::TimeoutError) do
          AiGateway.analyze_study_images(
            task: :extract_mistakes,
            images: [
              {
                bytes: asset.file.download,
                filename: asset.file.filename.to_s,
                content_type: asset.file.content_type.presence || "image/jpeg"
              }
            ],
            prompt: build_vision_prompt(student: student),
            context: {
              student_nickname: student.nickname,
              grade: student.grade
            }
          )
        end

        normalized = parse_mistakes(raw_result, grade: student.grade)
        if normalized.empty?
          mark_empty!(extraction.id)
          return
        end

        texts_to_check = normalized.flat_map { |m| [ m[:question_summary], m[:cause_diagnosis], *m[:knowledge_tags] ] }
        Security::ContentModerationGuard.verify_texts!(values: texts_to_check, user: extraction.requested_by_user)

        now = Time.current
        ActiveRecord::Base.transaction do
          locked = MistakeExtraction.lock.find_by(id: extraction.id)
          return if locked.nil? || locked.status != MistakeExtraction::STATUS_PROCESSING

          normalized.each do |item|
            MistakeRecord.create!(
              campus_id: locked.campus_id,
              student_id: locked.student_id,
              daily_report_id: locked.daily_report_id,
              daily_report_photo_id: locked.daily_report_photo_id,
              mistake_extraction_id: locked.id,
              source_media_asset_id: locked.media_asset_id,
              recorded_date: locked.recorded_date,
              grade: student.grade,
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

          locked.update!(
            status: MistakeExtraction::STATUS_SUCCEEDED,
            extracted_count: normalized.size,
            error_code: nil,
            error_message: nil,
            completed_at: now
          )
        end
      rescue AiGateway::TimeoutError
        mark_failed!(
          extraction_id,
          code: "ai_timeout",
          message: "AI 视觉识题超过 #{AiGateway.timeout_seconds} 秒超时，请点击“一键重试识别”或“基于此照片手动补录”。"
        )
      rescue Security::ContentModerationGuard::RejectedError => e
        mark_failed!(
          extraction_id,
          code: "content_safety",
          message: "#{e.message}，请改为基于此照片手动补录规范错题内容。"
        )
      rescue AiGateway::Error, StandardError => e
        Rails.logger.warn("[Mistakes::Extractor] extraction_id=#{extraction_id} failed: #{e.message}")
        mark_failed!(
          extraction_id,
          code: "ai_error",
          message: "AI 视觉识题服务暂时不可用，请点击“一键重试识别”或“基于此照片手动补录”。"
        )
      end

      private

      def claim_for_processing(extraction_id)
        ActiveRecord::Base.transaction do
          record = MistakeExtraction.lock.includes(:student, :media_asset, :requested_by_user).find_by(id: extraction_id)
          return nil if record.nil? || record.status != MistakeExtraction::STATUS_QUEUED

          record.update!(status: MistakeExtraction::STATUS_PROCESSING)
          record
        end
      end

      def mark_empty!(extraction_id)
        ActiveRecord::Base.transaction do
          locked = MistakeExtraction.lock.find_by(id: extraction_id)
          return if locked.nil? || locked.status != MistakeExtraction::STATUS_PROCESSING

          locked.update!(
            status: MistakeExtraction::STATUS_EMPTY,
            extracted_count: 0,
            error_code: "no_mistakes_detected",
            error_message: "未能从照片中切分出有效错题，请点击“一键重试识别”或“基于此照片手动补录”。",
            completed_at: Time.current
          )
        end
      end

      def mark_failed!(extraction_id, code:, message:)
        ActiveRecord::Base.transaction do
          locked = MistakeExtraction.lock.find_by(id: extraction_id)
          return if locked.nil? || locked.status != MistakeExtraction::STATUS_PROCESSING

          locked.update!(
            status: MistakeExtraction::STATUS_FAILED,
            extracted_count: 0,
            error_code: code.to_s.slice(0, 40),
            error_message: message.to_s.slice(0, 200),
            completed_at: Time.current
          )
        end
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

      def load_and_authorize_staff_student!(access:, student_id:)
        student = Student.includes(:campus, :school_class, :care_group).find(student_id)
        access.authorize_staff_student!(student)
        student
      end

      def ensure_in_care!(student:)
        return if student.in_care_on?(today: Date.current)

        raise DomainError.new(
          code: "student_not_in_care",
          message: "该学员当前未处于在托状态，暂不可上传或新增错题记录"
        )
      end
    end
  end
end
