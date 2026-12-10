module Mistakes
  # Deep domain module owning the Staff and Parent Mistake Book queries, filtering,
  # manual creation, tutor field corrections, and 3-stage mastery status transitions.
  class Book
    class << self
      def staff_index(access:, student_id:, subject: nil, status: nil, knowledge_tag: nil)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        base_scope = student.mistake_records.with_associations
        filtered = apply_filters(base_scope, subject: subject, status: status, knowledge_tag: knowledge_tag)

        active_extractions = student.mistake_extractions
          .includes(:media_asset)
          .attention_needed_or_active
          .recent_first
          .limit(10)

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          summary: Mistakes::Serializers.summary(base_scope),
          available_subjects: MistakeRecord::SUBJECTS,
          available_tags: Mistakes::Serializers.available_tags(base_scope),
          active_extractions: active_extractions.map { |ext| Mistakes::Serializers.extraction(ext) },
          mistakes: filtered.recent_first.map { |record| Mistakes::Serializers.mistake(record) }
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
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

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
        end

        reloaded = MistakeRecord.with_associations.find(record.id)
        { mistake: Mistakes::Serializers.mistake(reloaded) }
      end

      def update!(access:, actor:, student_id:, mistake_id:, attributes:)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

        record = student.mistake_records.find(mistake_id)
        updates = {}
        texts_to_moderate = []

        if attributes.key?(:subject)
          updates[:subject] = attributes[:subject].to_s.strip
        end
        if attributes.key?(:question_summary)
          val = attributes[:question_summary].to_s.strip
          updates[:question_summary] = val
          texts_to_moderate << val
        end
        if attributes.key?(:cause_diagnosis)
          val = attributes[:cause_diagnosis].to_s.strip
          updates[:cause_diagnosis] = val
          texts_to_moderate << val
        end
        if attributes.key?(:knowledge_tags)
          tags = MistakeRecord.sanitize_tags(attributes[:knowledge_tags])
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
        record.update!(updates)

        reloaded = MistakeRecord.with_associations.find(record.id)
        { mistake: Mistakes::Serializers.mistake(reloaded) }
      end

      def update_status!(access:, actor:, student_id:, mistake_id:, status:)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

        record = student.mistake_records.find(mistake_id)
        updates = { updated_by_user: actor }
        apply_status_updates!(updates: updates, record: record, status: status, actor: actor, force_stamp: true)
        record.update!(updates)

        reloaded = MistakeRecord.with_associations.find(record.id)
        { mistake: Mistakes::Serializers.mistake(reloaded) }
      end

      def load_and_authorize_staff_student!(access:, student_id:)
        student = Student.includes(:campus, :school_class, :care_group).find(student_id)
        access.authorize_staff_student!(student)
        student
      end

      def ensure_in_care!(student:, message: "该学员当前未处于在托状态，暂不可新增或修改错题记录")
        return if student.in_care_on?(today: Date.current)

        raise DomainError.new(
          code: "student_not_in_care",
          message: message
        )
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
          mistakes: filtered.recent_first.map { |record| Mistakes::Serializers.mistake(record) }
        }
      end

      def parent_show(access:, student_id:, mistake_id:)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        record = student.mistake_records.parent_visible.with_associations.find(mistake_id)

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          readonly_expired_notice: Mistakes::Serializers.expired_readonly_notice(student),
          mistake: Mistakes::Serializers.mistake(record)
        }
      end

      private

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

      def apply_status_updates!(updates:, record:, status:, actor:, force_stamp: false)
        next_status = status.to_s.strip
        validate_status!(next_status)
        return unless force_stamp || next_status != record.status

        updates[:status] = next_status
        updates[:status_updated_at] = Time.current
        updates[:status_updated_by_user] = actor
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
