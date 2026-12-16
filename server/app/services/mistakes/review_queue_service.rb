module Mistakes
  # Deep domain module owning the 3 / 7 / 21-day Spaced Review Queue (巩固复测队列):
  # daily sweep aggregation, multi-campus Access::Scope-guarded queue queries,
  # single-student due/overdue summaries, and PracticeSheet auto-preselection ordering.
  class ReviewQueueService
    class << self
      # Deterministic daily sweep invoked by Mistakes::ReviewQueueSweepJob.
      # Strictly excludes expired and archived students without mutating historical mistake records.
      def daily_sweep!(today: Date.current)
        target_date = normalize_date!(today)
        rows = MistakeRecord
          .due_for_review(target_date)
          .joins(:student)
          .merge(Student.in_care(today: target_date))
          .pluck(:campus_id, :student_id, :next_review_on)

        campus_buckets = Hash.new do |hash, key|
          hash[key] = { due_total_count: 0, due_today_count: 0, overdue_count: 0, student_ids: [] }
        end
        all_student_ids = []
        due_today_count = 0
        overdue_count = 0

        rows.each do |campus_id, student_id, next_review_on|
          all_student_ids << student_id
          bucket = campus_buckets[campus_id]
          bucket[:due_total_count] += 1
          bucket[:student_ids] << student_id

          if next_review_on < target_date
            overdue_count += 1
            bucket[:overdue_count] += 1
          else
            due_today_count += 1
            bucket[:due_today_count] += 1
          end
        end

        campus_counts = campus_buckets.transform_values do |bucket|
          {
            due_total_count: bucket[:due_total_count],
            due_today_count: bucket[:due_today_count],
            overdue_count: bucket[:overdue_count],
            student_count: bucket[:student_ids].uniq.size
          }
        end

        summary = {
          sweep_date: target_date.iso8601,
          eligible_student_count: all_student_ids.uniq.size,
          due_total_count: rows.size,
          due_today_count: due_today_count,
          overdue_count: overdue_count,
          campus_counts: campus_counts
        }

        Rails.logger.info(
          "[Mistakes::ReviewQueueService] daily_sweep date=#{summary[:sweep_date]} " \
          "students=#{summary[:eligible_student_count]} due_total=#{summary[:due_total_count]} " \
          "overdue=#{summary[:overdue_count]} due_today=#{summary[:due_today_count]}"
        )
        summary
      end

      # Staff (Tutor / Manager) Review Queue query strictly bounded by Access::Scope.
      # Automatically excludes expired and archived students and sorts by student urgency
      # and overdue duration descending (oldest next_review_on first).
      def queue_for(
        access:,
        campus_id: nil,
        care_group_id: nil,
        student_id: nil,
        subject: nil,
        date: Date.current,
        overdue_only: false
      )
        target_date = normalize_date!(date)
        only_overdue = ActiveModel::Type::Boolean.new.cast(overdue_only) == true
        resolved_campus_id = campus_id.present? ? campus_id.to_i : nil
        resolved_care_group_id = care_group_id.present? ? care_group_id.to_i : nil
        resolved_student_id = student_id.present? ? student_id.to_i : nil
        cleaned_subject = subject.to_s.strip.presence

        # Enforce multi-campus & student authorization boundaries upfront via Access::Scope.
        access.authorize_campus!(resolved_campus_id) if resolved_campus_id.present?
        care_group = access.authorize_care_group!(resolved_care_group_id) if resolved_care_group_id.present?
        target_student = access.load_staff_student!(resolved_student_id) if resolved_student_id.present?

        eligible_students = access.students.in_care(today: target_date)
        eligible_students = eligible_students.where(campus_id: resolved_campus_id) if resolved_campus_id.present?
        eligible_students = eligible_students.where(care_group_id: care_group.id) if care_group.present?
        eligible_students = eligible_students.where(id: target_student.id) if target_student.present?

        scope = MistakeRecord
          .includes(
            :source_media_asset,
            :status_updated_by_user,
            :created_by_user,
            :updated_by_user,
            :daily_report,
            student: [ :campus, :school_class, :care_group ]
          )
          .joins(:student)
          .merge(eligible_students)

        scope = only_overdue ? scope.overdue_for_review(target_date) : scope.due_for_review(target_date)
        scope = scope.where(subject: cleaned_subject) if cleaned_subject.present?

        records = scope.to_a
        grouped_by_student = records.group_by(&:student_id)

        # Sort student buckets by earliest next_review_on ASC (longest overdue first),
        # then by due item count DESC, then by student_id ASC for deterministic ordering.
        student_groups = grouped_by_student.values.map do |student_records|
          sorted_records = sort_due_records(student_records)
          student = sorted_records.first.student
          overdue_items = sorted_records.select { |rec| rec.review_overdue?(target_date) }
          due_today_items = sorted_records.select { |rec| rec.review_due_today?(target_date) }
          earliest_date = sorted_records.first.next_review_on
          max_overdue = overdue_items.map { |rec| rec.overdue_days(target_date) }.max || 0

          {
            sort_key: [ earliest_date, -sorted_records.size, student.id ],
            records: sorted_records,
            payload: {
              student: Students::Serializer.brief(student, today: target_date, include_contact_phone: true),
              due_total_count: sorted_records.size,
              due_today_count: due_today_items.size,
              overdue_count: overdue_items.size,
              max_overdue_days: max_overdue,
              earliest_next_review_on: earliest_date.iso8601,
              preselected_mistake_ids: sorted_records.first(PracticeSheet::MAX_MISTAKES).map(&:id),
              items: sorted_records.map { |rec| Mistakes::Serializers.review_queue_item(rec, today: target_date) }
            }
          }
        end

        student_groups.sort_by! { |entry| entry[:sort_key] }
        ordered_records = student_groups.flat_map { |entry| entry[:records] }

        stage_counts = ordered_records.each_with_object(Hash.new(0)) { |rec, acc| acc[rec.review_stage] += 1 }
        total_overdue = ordered_records.count { |rec| rec.review_overdue?(target_date) }
        total_due_today = ordered_records.count { |rec| rec.review_due_today?(target_date) }

        {
          date: target_date.iso8601,
          filters: {
            campus_id: resolved_campus_id,
            care_group_id: resolved_care_group_id,
            student_id: resolved_student_id,
            subject: cleaned_subject,
            overdue_only: only_overdue
          },
          summary: {
            due_total_count: ordered_records.size,
            due_today_count: total_due_today,
            overdue_count: total_overdue,
            student_count: student_groups.size,
            stage_counts: {
              stage_1_count: stage_counts[MistakeRecord::REVIEW_STAGE_DAY_3],
              stage_2_count: stage_counts[MistakeRecord::REVIEW_STAGE_DAY_7],
              stage_3_count: stage_counts[MistakeRecord::REVIEW_STAGE_DAY_21]
            }
          },
          students: student_groups.map { |entry| entry[:payload] },
          items: ordered_records.map { |rec| Mistakes::Serializers.review_queue_item(rec, today: target_date) }
        }
      end

      # Returns due/overdue MistakeRecords for a single in-care student ordered by overdue duration DESC.
      def due_mistakes_for_student(student:, today: Date.current, subject: nil, limit: nil)
        target_date = normalize_date!(today)
        return [] unless student&.in_care_on?(today: target_date)

        scope = student.mistake_records.due_for_review(target_date)
        scope = scope.where(subject: subject.to_s.strip) if subject.present?
        scope = scope.order(next_review_on: :asc, review_stage: :asc, id: :asc)
        scope = scope.limit(limit) if limit.present?
        scope.to_a
      end

      # Single-student review queue summary & top preselected IDs (capped at PracticeSheet::MAX_MISTAKES).
      # Returns zero counts and empty preselection when the student is expired or archived.
      def student_queue_summary(student:, today: Date.current)
        target_date = normalize_date!(today)
        unless student&.in_care_on?(today: target_date)
          return {
            as_of_date: target_date.iso8601,
            due_total_count: 0,
            due_today_count: 0,
            overdue_count: 0,
            upcoming_count: 0,
            max_overdue_days: 0,
            preselected_review_mistake_ids: []
          }
        end

        active_records = student.mistake_records
          .active_in_review_queue
          .order(next_review_on: :asc, review_stage: :asc, id: :asc)
          .to_a

        due_records = active_records.select { |rec| rec.review_due?(target_date) }
        overdue_records = due_records.select { |rec| rec.review_overdue?(target_date) }
        due_today_records = due_records.select { |rec| rec.review_due_today?(target_date) }
        upcoming_count = active_records.size - due_records.size
        max_overdue = overdue_records.map { |rec| rec.overdue_days(target_date) }.max || 0

        {
          as_of_date: target_date.iso8601,
          due_total_count: due_records.size,
          due_today_count: due_today_records.size,
          overdue_count: overdue_records.size,
          upcoming_count: upcoming_count,
          max_overdue_days: max_overdue,
          preselected_review_mistake_ids: due_records.first(PracticeSheet::MAX_MISTAKES).map(&:id)
        }
      end

      # Atomic idempotent reverse-tick settlement for a ready PracticeSheet.
      # Delegates to Mistakes::ReviewSettlement while keeping ReviewQueueService the single entry seam.
      def settle_practice_sheet!(
        access:,
        actor:,
        student_id:,
        sheet_id:,
        failed_mistake_ids:,
        idempotency_key:,
        mistake_ids: nil,
        today: Date.current
      )
        Mistakes::ReviewSettlement.settle_practice_sheet!(
          access: access,
          actor: actor,
          student_id: student_id,
          sheet_id: sheet_id,
          failed_mistake_ids: failed_mistake_ids,
          idempotency_key: idempotency_key,
          mistake_ids: mistake_ids,
          today: today
        )
      end

      # Single-mistake manual review pass/fail entrypoint sharing the exact spaced-review state machine.
      def record_manual_review!(access:, actor:, student_id:, mistake_id:, outcome:, today: Date.current)
        Mistakes::ReviewSettlement.record_manual_review!(
          access: access,
          actor: actor,
          student_id: student_id,
          mistake_id: mistake_id,
          outcome: outcome,
          today: today
        )
      end

      private

      def sort_due_records(records)
        records.sort_by { |rec| [ rec.next_review_on, rec.review_stage.to_i, rec.id ] }
      end

      def normalize_date!(value)
        return Date.current if value.blank?
        return value if value.is_a?(Date)

        Input::IsoDate.parse!(value.to_s, default: Date.current, message: "复测队列日期格式无效，请使用 YYYY-MM-DD 格式")
      end
    end
  end
end
