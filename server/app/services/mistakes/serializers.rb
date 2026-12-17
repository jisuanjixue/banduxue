module Mistakes
  # Shared JSON serializers for MistakeExtraction and MistakeRecord across Staff and Parent views.
  module Serializers
    module_function

    def photo_asset(asset)
      asset&.signed_payload
    end

    def extraction(record, include_photo: true)
      return nil if record.nil?

      payload = {
        id: record.id,
        student_id: record.student_id,
        daily_report_id: record.daily_report_id,
        daily_report_photo_id: record.daily_report_photo_id,
        media_asset_id: record.media_asset_id,
        recorded_date: record.recorded_date.iso8601,
        status: record.status,
        status_label: record.status_label,
        extracted_count: record.extracted_count,
        error_code: record.error_code,
        error_message: record.error_message,
        can_retry: record.can_retry?,
        created_at: record.created_at&.iso8601,
        completed_at: record.completed_at&.iso8601
      }
      payload[:photo] = photo_asset(record.media_asset) if include_photo
      payload
    end

    # Serializes a MistakeRecord for either :staff (full spaced-review queue metadata)
    # or :parent (gentle positive progress wording, strictly omitting overdue countdowns).
    def mistake(record, audience: :staff, today: Date.current)
      payload = {
        id: record.id,
        student_id: record.student_id,
        campus_id: record.campus_id,
        daily_report_id: record.daily_report_id,
        daily_report_photo_id: record.daily_report_photo_id,
        mistake_extraction_id: record.mistake_extraction_id,
        recorded_date: record.recorded_date.iso8601,
        grade: record.grade,
        subject: record.subject,
        question_summary: record.question_summary,
        knowledge_tags: Array(record.knowledge_tags),
        cause_diagnosis: record.cause_diagnosis,
        status: record.status,
        status_label: record.status_label,
        next_status: record.next_status,
        next_status_label: record.next_status_label,
        status_updated_at: record.status_updated_at&.iso8601,
        status_updated_time_label: Display::Formatting.time_hhmm(record.status_updated_at),
        status_updated_by_name: Display::Formatting.user_name(record.status_updated_by_user, fallback: "辅导老师"),
        updated_by_name: Display::Formatting.user_name(record.updated_by_user, fallback: "辅导老师"),
        source: record.source,
        source_label: record.source_label,
        source_media_asset_id: record.source_media_asset_id,
        source_photo: photo_asset(record.source_media_asset),
        created_at: record.created_at&.iso8601,
        updated_at: record.updated_at&.iso8601
      }

      if audience.to_sym == :parent
        parent_extra = {
          review_progress_label: record.parent_progress_label,
          mastery_evidence_count: record.mastery_evidence_count
        }
        published_card = guide_card(record.mistake_guide_card, audience: :parent)
        parent_extra[:guide_card] = published_card if published_card.present?
        payload.merge(parent_extra)
      else
        payload.merge(
          review_stage: record.review_stage,
          review_stage_label: record.review_stage_label,
          next_pass_stage_label: record.next_pass_stage_label,
          review_interval_days: record.review_interval_days,
          next_review_on: record.next_review_on&.iso8601,
          last_reviewed_at: record.last_reviewed_at&.iso8601,
          review_retry_count: record.review_retry_count,
          mastery_evidence_count: record.mastery_evidence_count,
          review_state: record.review_state(today),
          is_review_due: record.review_due?(today),
          is_review_overdue: record.review_overdue?(today),
          overdue_days: record.overdue_days(today),
          guide_card: guide_card(record.mistake_guide_card, audience: :staff)
        )
      end
    end

    # Staff Review Queue item serializer extending the staff MistakeRecord payload
    # with student, campus, and care group context for multi-student queue lists.
    def review_queue_item(record, today: Date.current)
      student = record.student
      mistake(record, audience: :staff, today: today).merge(
        student_name: student&.full_name,
        student_nickname: student&.nickname,
        campus_name: student&.campus&.name,
        care_group_id: student&.care_group_id,
        care_group_name: student&.care_group&.name
      )
    end

    def review_batch_summary(batch)
      raw = (batch.summary_payload || {}).transform_keys(&:to_s)
      {
        total_count: raw.fetch("total_count", batch.total_count).to_i,
        passed_count: raw.fetch("passed_count", batch.passed_count).to_i,
        advanced_to_day_3_count: raw.fetch("advanced_to_day_3_count", 0).to_i,
        advanced_to_day_7_count: raw.fetch("advanced_to_day_7_count", 0).to_i,
        advanced_to_day_21_count: raw.fetch("advanced_to_day_21_count", 0).to_i,
        mastered_count: raw.fetch("mastered_count", batch.mastered_count).to_i,
        failed_count: raw.fetch("failed_count", batch.failed_count).to_i,
        skipped_mastered_count: raw.fetch("skipped_mastered_count", 0).to_i
      }
    end

    def review_batch(batch)
      return nil if batch.nil?

      summary = review_batch_summary(batch)
      {
        id: batch.id,
        campus_id: batch.campus_id,
        student_id: batch.student_id,
        practice_sheet_id: batch.practice_sheet_id,
        operator_user_id: batch.operator_user_id,
        operator_name: Display::Formatting.user_name(batch.operator_user, fallback: "辅导老师"),
        idempotency_key: batch.idempotency_key,
        total_count: batch.total_count,
        passed_count: batch.passed_count,
        failed_count: batch.failed_count,
        mastered_count: batch.mastered_count,
        advanced_to_day_3_count: summary[:advanced_to_day_3_count],
        advanced_to_day_7_count: summary[:advanced_to_day_7_count],
        advanced_to_day_21_count: summary[:advanced_to_day_21_count],
        skipped_mastered_count: summary[:skipped_mastered_count],
        settled_at: batch.settled_at&.iso8601,
        settled_time_label: Display::Formatting.time_hhmm(batch.settled_at)
      }
    end

    def review_event(event)
      return nil if event.nil?

      {
        id: event.id,
        campus_id: event.campus_id,
        student_id: event.student_id,
        mistake_record_id: event.mistake_record_id,
        mistake_review_batch_id: event.mistake_review_batch_id,
        practice_sheet_id: event.practice_sheet_id,
        operator_user_id: event.operator_user_id,
        operator_name: Display::Formatting.user_name(event.operator_user, fallback: "辅导老师"),
        stage_before: event.stage_before,
        stage_after: event.stage_after,
        status_before: event.status_before,
        status_after: event.status_after,
        outcome: event.outcome,
        source: event.source,
        recorded_at: event.recorded_at&.iso8601
      }
    end

    # Serializes a MistakeGuideCard for either :staff (full draft/fallback/cache metadata)
    # or :parent (ONLY when published; strictly returns nil for queued/generating/draft/ai_fallback,
    # always enforces answer_default_folded: true, and strips internal staff/fallback metadata).
    def guide_card(card, audience: :staff)
      return nil if card.nil?

      if audience.to_sym == :parent
        return nil unless card.published?

        return {
          id: card.id,
          mistake_record_id: card.mistake_record_id,
          status: card.status,
          status_label: card.status_label,
          prompt_version: card.prompt_version,
          step1_focus: card.step1_focus,
          step2_hint: card.step2_hint,
          step3_mini_check: card.step3_mini_check,
          folded_answer: card.folded_answer,
          answer_default_folded: true,
          published_via: card.published_via,
          approved_at: card.approved_at&.iso8601
        }
      end

      {
        id: card.id,
        campus_id: card.campus_id,
        student_id: card.student_id,
        mistake_record_id: card.mistake_record_id,
        status: card.status,
        status_label: card.status_label,
        prompt_version: card.prompt_version,
        content_hash: card.content_hash,
        cache_hit: card.cache_hit,
        cache_eligible: card.cache_eligible,
        manually_edited: card.manually_edited,
        fallback_reason: card.fallback_reason,
        fallback_reason_label: card.fallback_reason_label,
        trigger_source: card.trigger_source,
        trigger_source_label: card.trigger_source_label,
        step1_focus: card.step1_focus,
        step2_hint: card.step2_hint,
        step3_mini_check: card.step3_mini_check,
        folded_answer: card.folded_answer,
        answer_default_folded: card.answer_default_folded,
        generation_duration_ms: card.generation_duration_ms,
        can_edit: card.editable?,
        can_retry: card.can_retry?,
        updated_by_name: card.updated_by_user ? Display::Formatting.user_name(card.updated_by_user, fallback: "辅导老师") : nil,
        approved_by_name: card.approved_by_user ? Display::Formatting.user_name(card.approved_by_user, fallback: "辅导老师") : nil,
        approved_at: card.approved_at&.iso8601,
        published_via: card.published_via,
        generated_at: card.generated_at&.iso8601,
        updated_at: card.updated_at&.iso8601
      }
    end

    def summary(scope)
      counts = scope.reorder(nil).group(:status).count
      pending = counts.fetch(MistakeRecord::STATUS_PENDING, 0)
      corrected = counts.fetch(MistakeRecord::STATUS_CORRECTED, 0)
      mastered = counts.fetch(MistakeRecord::STATUS_MASTERED, 0)
      {
        total_count: pending + corrected + mastered,
        pending_count: pending,
        corrected_count: corrected,
        mastered_count: mastered
      }
    end

    def available_tags(scope)
      freq = Hash.new(0)
      scope.reorder(nil).pluck(:knowledge_tags).each do |tags|
        Array(tags).each do |tag|
          cleaned = tag.to_s.strip
          freq[cleaned] += 1 if cleaned.present?
        end
      end
      freq.sort_by { |tag, count| [ -count, tag ] }.map(&:first)
    end

    def expired_readonly_notice(student)
      Students::Serializer.expired_readonly_notice(
        student,
        archive_label: "过往个人错题本、含错题作业原图与错因解析"
      )
    end
  end
end
