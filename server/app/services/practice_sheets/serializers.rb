module PracticeSheets
  # JSON serializer for PracticeSheet list, detail, private signed A4 PDF link,
  # and associated MistakeRecords mastery progress.
  module Serializers
    module_function

    def pdf_file(asset)
      asset&.signed_payload(include_file_meta: true, default_content_type: "application/pdf")
    end

    def practice_sheet(sheet, source_mistakes:, today: Date.current, latest_review_batch: nil)
      mistakes = Array(source_mistakes)

      all_mastered = mistakes.any? && mistakes.all? { |m| m.status == MistakeRecord::STATUS_MASTERED }
      cards = mistakes.filter_map(&:mistake_guide_card)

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
        is_published: sheet.published?,
        published_at: sheet.published_at&.iso8601,
        published_by_name: sheet.published_by_user ? Display::Formatting.user_name(sheet.published_by_user, fallback: "辅导老师") : nil,
        bundled_guide_cards_summary: {
          total_count: cards.size,
          draft_count: cards.count(&:draft?),
          fallback_count: cards.count(&:ai_fallback?),
          published_count: cards.count(&:published?),
          in_flight_count: cards.count(&:in_flight?)
        },
        source_mistake_ids: Array(sheet.source_mistake_ids).map(&:to_i),
        source_mistakes: mistakes.map { |m| source_mistake_brief(m, today: today) },
        questions: Array(sheet.questions),
        pdf_media_asset_id: sheet.pdf_media_asset_id,
        pdf_file: pdf_file(sheet.pdf_media_asset),
        mastered_at: sheet.mastered_at&.iso8601,
        mastered_by_name: sheet.mastered_by_user ? Display::Formatting.user_name(sheet.mastered_by_user, fallback: "辅导老师") : nil,
        all_source_mistakes_mastered: all_mastered,
        latest_review_batch: Mistakes::Serializers.review_batch(latest_review_batch),
        created_by_name: Display::Formatting.user_name(sheet.created_by_user, fallback: "辅导老师"),
        created_at: sheet.created_at&.iso8601,
        completed_at: sheet.completed_at&.iso8601
      }
    end

    def source_mistake_brief(record, today: Date.current)
      {
        id: record.id,
        subject: record.subject,
        status: record.status,
        status_label: record.status_label,
        knowledge_tags: Array(record.knowledge_tags),
        question_summary: record.question_summary,
        review_stage: record.review_stage,
        review_stage_label: record.review_stage_label,
        next_pass_stage_label: record.next_pass_stage_label,
        next_review_on: record.next_review_on&.iso8601,
        review_retry_count: record.review_retry_count,
        mastery_evidence_count: record.mastery_evidence_count,
        is_review_due: record.review_due?(today),
        is_review_overdue: record.review_overdue?(today),
        guide_card: Mistakes::Serializers.guide_card(record.mistake_guide_card, audience: :staff)
      }
    end
  end
end
