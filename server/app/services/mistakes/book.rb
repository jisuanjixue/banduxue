module Mistakes
  # Deep domain module owning the Staff and Parent Mistake Book queries, filtering,
  # manual creation, tutor field corrections, and 3-stage mastery status transitions.
  class Book
    IN_CARE_REQUIRED_MESSAGE = "该学员当前未处于在托状态，暂不可新增或修改错题记录"

    class << self
      def staff_index(access:, student_id:, subject: nil, status: nil, knowledge_tag: nil, date: Date.current)
        student = access.load_staff_student!(student_id)
        target_date = date || Date.current
        base_scope = student.mistake_records.with_associations
        filtered = apply_filters(base_scope, subject: subject, status: status, knowledge_tag: knowledge_tag)

        active_extractions = student.mistake_extractions
          .includes(:media_asset)
          .attention_needed_or_active
          .recent_first
          .limit(10)

        ordered_mistakes = order_staff_mistakes(filtered.recent_first.to_a, student: student, today: target_date)

        {
          student: Students::Serializer.brief(student, today: target_date, include_contact_phone: true),
          summary: Mistakes::Serializers.summary(base_scope),
          review_queue: Mistakes::ReviewQueueService.student_queue_summary(student: student, today: target_date),
          available_subjects: MistakeRecord::SUBJECTS,
          available_tags: Mistakes::Serializers.available_tags(base_scope),
          active_extractions: active_extractions.map { |ext| Mistakes::Serializers.extraction(ext) },
          mistakes: ordered_mistakes.map { |record| Mistakes::Serializers.mistake(record, audience: :staff, today: target_date) }
        }
      end

      def create_manual!(
        access:,
        actor:,
        student_id:,
        subject:,
        question_summary:,
        knowledge_tags:,
        cause_diagnosis:,
        recorded_date: nil,
        mistake_extraction_id: nil,
        source_media_asset_id: nil
      )
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        sanitized_tags = MistakeRecord.sanitize_tags(knowledge_tags)
        Security::ContentModerationGuard.verify_texts!(
          values: [ question_summary, cause_diagnosis, *sanitized_tags ],
          user: actor
        )

        extraction =
          if mistake_extraction_id.present?
            student.mistake_extractions.find(mistake_extraction_id)
          end

        resolved_asset_id =
          if extraction.present?
            extraction.media_asset_id
          elsif source_media_asset_id.present?
            asset = MediaAsset.find_by(id: source_media_asset_id, student_id: student.id)
            raise DomainError.new(code: "invalid_source_photo", message: "关联的作业原图不属于当前学员") if asset.nil?

            asset.id
          end

        now = Time.current
        record = nil
        ActiveRecord::Base.transaction do
          record = MistakeRecord.create!(
            campus_id: student.campus_id,
            student_id: student.id,
            daily_report_id: extraction&.daily_report_id,
            daily_report_photo_id: extraction&.daily_report_photo_id,
            mistake_extraction_id: extraction&.id,
            source_media_asset_id: resolved_asset_id,
            recorded_date: recorded_date || extraction&.recorded_date || Date.current,
            grade: student.grade,
            subject: subject.to_s.strip,
            question_summary: question_summary.to_s.strip,
            knowledge_tags: sanitized_tags,
            cause_diagnosis: cause_diagnosis.to_s.strip,
            status: MistakeRecord::STATUS_PENDING,
            status_updated_at: now,
            status_updated_by_user: actor,
            source: MistakeRecord::SOURCE_MANUAL,
            created_by_user: actor,
            updated_by_user: actor
          )

          if extraction.present?
            extraction.lock!
            new_count = extraction.mistake_records.count
            if extraction.can_retry?
              extraction.update!(
                status: MistakeExtraction::STATUS_RESOLVED_MANUAL,
                extracted_count: new_count,
                error_code: nil,
                error_message: nil,
                completed_at: now
              )
            else
              extraction.update!(extracted_count: new_count)
            end
          end

          Memory::LearningMemoryService.sync_snapshots_for_mistake!(record, now: now)
        end

        Mistakes::SocraticGuideService.enqueue_if_top_weak_knowledge!(
          mistake_record: record,
          actor: actor,
          as_of: now
        )

        reloaded = MistakeRecord.with_associations.find(record.id)
        { mistake: Mistakes::Serializers.mistake(reloaded) }
      end

      def update!(access:, actor:, student_id:, mistake_id:, attributes:)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        record = student.mistake_records.find(mistake_id)
        updates = {}
        texts_to_moderate = []
        content_changed = false

        if attributes.key?(:subject)
          val = attributes[:subject].to_s.strip
          content_changed ||= (val != record.subject)
          updates[:subject] = val
        end
        if attributes.key?(:question_summary)
          val = attributes[:question_summary].to_s.strip
          content_changed ||= (val != record.question_summary)
          updates[:question_summary] = val
          texts_to_moderate << val
        end
        if attributes.key?(:cause_diagnosis)
          val = attributes[:cause_diagnosis].to_s.strip
          content_changed ||= (val != record.cause_diagnosis)
          updates[:cause_diagnosis] = val
          texts_to_moderate << val
        end
        if attributes.key?(:knowledge_tags)
          tags = MistakeRecord.sanitize_tags(attributes[:knowledge_tags])
          content_changed ||= (tags != Array(record.knowledge_tags))
          updates[:knowledge_tags] = tags
          texts_to_moderate.concat(tags)
        end
        if attributes.key?(:status)
          apply_status_updates!(updates: updates, record: record, status: attributes[:status], actor: actor)
        end

        if texts_to_moderate.any?
          Security::ContentModerationGuard.verify_texts!(values: texts_to_moderate, user: actor)
        end

        updates[:updated_by_user] = actor
        previous_subject = record.subject
        previous_tags = Array(record.knowledge_tags).dup
        now = Time.current
        ActiveRecord::Base.transaction do
          record.update!(updates)
          Memory::LearningMemoryService.sync_snapshots_for_mistake!(
            record,
            previous_subject: previous_subject,
            previous_knowledge_tags: previous_tags,
            now: now
          )
        end

        reloaded = MistakeRecord.with_associations.find(record.id)
        if content_changed
          Mistakes::SocraticGuideService.handle_mistake_updated!(
            mistake: reloaded,
            actor: actor,
            as_of: now
          )
          reloaded = MistakeRecord.with_associations.find(record.id)
        end

        { mistake: Mistakes::Serializers.mistake(reloaded) }
      end

      def update_status!(access:, actor:, student_id:, mistake_id:, status:)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        record = student.mistake_records.find(mistake_id)
        updates = { updated_by_user: actor }
        apply_status_updates!(updates: updates, record: record, status: status, actor: actor, force_stamp: true)
        ActiveRecord::Base.transaction do
          record.update!(updates)
          Memory::LearningMemoryService.sync_snapshots_for_mistake!(record)
        end

        reloaded = MistakeRecord.with_associations.find(record.id)
        { mistake: Mistakes::Serializers.mistake(reloaded) }
      end

      def parent_index(access:, student_id:, subject: nil, status: nil, knowledge_tag: nil)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        base_scope = student.mistake_records.parent_visible.with_associations
        filtered = apply_filters(base_scope, subject: subject, status: status, knowledge_tag: knowledge_tag)

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          readonly_expired_notice: Mistakes::Serializers.expired_readonly_notice(student),
          summary: Mistakes::Serializers.summary(base_scope),
          available_subjects: MistakeRecord::SUBJECTS,
          available_tags: Mistakes::Serializers.available_tags(base_scope),
          mistakes: filtered.recent_first.map { |record| Mistakes::Serializers.mistake(record, audience: :parent) }
        }
      end

      def parent_show(access:, student_id:, mistake_id:)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        record = student.mistake_records.parent_visible.with_associations.find(mistake_id)

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          readonly_expired_notice: Mistakes::Serializers.expired_readonly_notice(student),
          mistake: Mistakes::Serializers.mistake(record, audience: :parent)
        }
      end

      # Parent GET /api/v1/parent/students/:student_id/mistakes/:id/guide_card
      # Rejects direct queries for unpublished (`queued`, `generating`, `draft`, `ai_fallback`)
      # cards with 403 Access::DeniedError while allowing historical read-only access for
      # bound parents even after a student expires.
      def parent_guide_card(access:, student_id:, mistake_id:)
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

      # Sole-writer entrypoint invoked by DailyReports::Publishing when unchecking
      # `contains_mistake` (ai_only: true) or deleting an unsent draft photo (ai_only: false).
      def purge_for_unsent_photo!(photo:, ai_only: false)
        ActiveRecord::Base.transaction do
          target_scope = ai_only ? photo.mistake_records.where(source: MistakeRecord::SOURCE_AI_VISION) : photo.mistake_records
          affected_buckets = target_scope.to_a.map { |rec| Memory::LearningMemoryService.knowledge_identity_for(rec) }

          if ai_only
            photo.mistake_records.where(source: MistakeRecord::SOURCE_AI_VISION).destroy_all
            extraction = photo.mistake_extraction
            extraction&.destroy! if extraction.present? && extraction.mistake_records.none?
          else
            photo.mistake_records.destroy_all
            photo.mistake_extraction&.destroy!
          end

          if affected_buckets.any? && photo.daily_report&.student.present?
            Memory::LearningMemoryService.sync_snapshot_buckets!(
              student: photo.daily_report.student,
              buckets: affected_buckets
            )
          end
        end
      end

      def media_asset_referenced?(media_asset_id)
        return false if media_asset_id.blank?

        MistakeRecord.exists?(source_media_asset_id: media_asset_id) ||
          MistakeExtraction.exists?(media_asset_id: media_asset_id)
      end

      # Sole-writer entrypoint invoked by PracticeSheets::Generator#batch_master! inside
      # its DB transaction so batch mastery shares the exact canonical status audit invariant.
      def batch_master_in_transaction!(student:, mistake_ids:, actor:, now: Time.current)
        ids = Array(mistake_ids).map(&:to_i).uniq
        return [] if ids.empty?

        records = student.mistake_records.where(id: ids).order(:id).lock.to_a
        records.each do |record|
          updates = { updated_by_user: actor }
          apply_status_updates!(
            updates: updates,
            record: record,
            status: MistakeRecord::STATUS_MASTERED,
            actor: actor,
            force_stamp: true,
            now: now
          )
          record.update!(updates)
        end
        Memory::LearningMemoryService.sync_snapshots_for_mistakes!(
          student: student,
          mistake_records: records,
          now: now
        )
        records
      end

      private

      # Pins due/overdue review mistakes to the top (longest overdue first) for active in-care students
      # while preserving exact recent_first ordering for all other records.
      def order_staff_mistakes(records, student:, today:)
        return records unless student.in_care_on?(today: today)

        due_items, other_items = records.partition { |rec| rec.review_due?(today) }
        return records if due_items.empty?

        sorted_due = due_items.sort_by(&:due_review_sort_key)
        sorted_due + other_items
      end

      def apply_filters(scope, subject:, status:, knowledge_tag:)
        result = scope
        if subject.present? && MistakeRecord::SUBJECTS.include?(subject.to_s.strip)
          result = result.where(subject: subject.to_s.strip)
        end
        if status.present? && MistakeRecord::STATUSES.include?(status.to_s.strip)
          result = result.where(status: status.to_s.strip)
        end
        if knowledge_tag.present?
          result = result.with_knowledge_tag(knowledge_tag)
        end
        result
      end

      def apply_status_updates!(updates:, record:, status:, actor:, force_stamp: false, now: Time.current)
        next_status = status.to_s.strip
        validate_status!(next_status)
        return unless force_stamp || next_status != record.status

        updates[:status] = next_status
        updates[:status_updated_at] = now
        updates[:status_updated_by_user] = actor

        # Sole-writer spaced-review schedule hook:
        # - Entering corrected_on_site (or healing an unscheduled corrected record) enqueues
        #   stage 1 with next_review_on = today + 3 days, preserving any existing active schedule
        #   on repeat idempotent PATCH calls.
        # - Returning to pending_correction clears the active schedule.
        # - Direct transition to mastered marks stage 4 and clears next_review_on.
        case next_status
        when MistakeRecord::STATUS_CORRECTED
          if record.status != MistakeRecord::STATUS_CORRECTED || !record.active_review_scheduled?
            stage_1_days = MistakeRecord::REVIEW_INTERVAL_DAYS.fetch(MistakeRecord::REVIEW_STAGE_DAY_3)
            updates[:review_stage] = MistakeRecord::REVIEW_STAGE_DAY_3
            updates[:next_review_on] = now.in_time_zone.to_date + stage_1_days.days
          end
        when MistakeRecord::STATUS_PENDING
          updates[:review_stage] = MistakeRecord::REVIEW_STAGE_UNSCHEDULED
          updates[:next_review_on] = nil
        when MistakeRecord::STATUS_MASTERED
          updates[:review_stage] = MistakeRecord::REVIEW_STAGE_MASTERED
          updates[:next_review_on] = nil
        end
      end

      def validate_status!(status)
        return if MistakeRecord::STATUSES.include?(status)

        raise DomainError.new(
          code: "invalid_mistake_status",
          message: "错题状态仅支持待订正（pending_correction）、当场已订正（corrected_on_site）或巩固已通关（mastered）"
        )
      end
    end
  end
end
