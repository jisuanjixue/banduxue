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
        payload.merge(
          review_progress_label: record.parent_progress_label,
          mastery_evidence_count: record.mastery_evidence_count
        )
      else
        payload.merge(
          review_stage: record.review_stage,
          review_stage_label: record.review_stage_label,
          review_interval_days: record.review_interval_days,
          next_review_on: record.next_review_on&.iso8601,
          last_reviewed_at: record.last_reviewed_at&.iso8601,
          review_retry_count: record.review_retry_count,
          mastery_evidence_count: record.mastery_evidence_count,
          review_state: record.review_state(today),
          is_review_due: record.review_due?(today),
          is_review_overdue: record.review_overdue?(today),
          overdue_days: record.overdue_days(today)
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
