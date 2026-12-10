module PracticeSheets
  # JSON serializer for PracticeSheet list, detail, private signed A4 PDF link,
  # and associated MistakeRecords mastery progress.
  module Serializers
    module_function

    def pdf_file(asset)
      return nil unless asset&.file&.attached?

      signed = asset.issue_signed_url
      {
        media_asset_id: asset.id,
        filename: asset.file.filename.to_s,
        byte_size: asset.file.byte_size,
        content_type: asset.file.content_type.presence || "application/pdf",
        storage_public: ActiveStorage::Blob.service.public?,
        signed_url: signed[:signed_url],
        expires_in_seconds: signed[:expires_in_seconds],
        expires_at: signed[:expires_at]
      }
    end

    def practice_sheet(sheet, source_mistakes: nil)
      mistakes =
        if source_mistakes.nil?
          MistakeRecord.where(student_id: sheet.student_id, id: Array(sheet.source_mistake_ids)).order(:id).to_a
        else
          Array(source_mistakes)
        end

      all_mastered = mistakes.any? && mistakes.all? { |m| m.status == MistakeRecord::STATUS_MASTERED }

      {
        id: sheet.id,
        student_id: sheet.student_id,
        campus_id: sheet.campus_id,
        title: sheet.title,
        practice_date: sheet.practice_date.iso8601,
        question_count: sheet.question_count,
        status: sheet.status,
        status_label: sheet.status_label,
        error_code: sheet.error_code,
        error_message: sheet.error_message,
        can_retry: sheet.can_retry?,
        source_mistake_ids: Array(sheet.source_mistake_ids).map(&:to_i),
        source_mistakes: mistakes.map { |m| source_mistake_brief(m) },
        questions: Array(sheet.questions),
        pdf_media_asset_id: sheet.pdf_media_asset_id,
        pdf_file: pdf_file(sheet.pdf_media_asset),
        mastered_at: sheet.mastered_at&.iso8601,
        mastered_by_name: sheet.mastered_by_user ? Display::Formatting.user_name(sheet.mastered_by_user, fallback: "辅导老师") : nil,
        all_source_mistakes_mastered: all_mastered,
        created_by_name: Display::Formatting.user_name(sheet.created_by_user, fallback: "辅导老师"),
        created_at: sheet.created_at&.iso8601,
        completed_at: sheet.completed_at&.iso8601
      }
    end

    def source_mistake_brief(record)
      {
        id: record.id,
        subject: record.subject,
        status: record.status,
        status_label: record.status_label,
        knowledge_tags: Array(record.knowledge_tags),
        question_summary: record.question_summary
      }
    end
  end
end
