module Mistakes
  # Single authoritative state machine for ALL MistakeRecord status & 3/7/21-day Review Queue transitions:
  # - Manual Mistake Book status changes (preserving tutor reopening of mastered -> pending_correction)
  # - Spaced-review settlement transitions (rejecting already-mastered records and advancing 0->1->2->3->4)
  class StateMachine
    class << self
      def validate_status!(status)
        return if MistakeRecord::STATUSES.include?(status)

        raise DomainError.new(
          code: "invalid_mistake_status",
          message: "错题状态仅支持待订正（pending_correction）、当场已订正（corrected_on_site）或巩固已通关（mastered）"
        )
      end

      # Builds canonical attribute updates for manual Mistake Book status changes.
      def manual_status_attributes(record:, status:, actor:, force_stamp: false, now: Time.current)
        next_status = status.to_s.strip
        validate_status!(next_status)
        return {} unless force_stamp || next_status != record.status

        updates = {
          status: next_status,
          status_updated_at: now,
          status_updated_by_user: actor,
          updated_by_user: actor
        }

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

        updates
      end

      def apply_manual_status!(record:, status:, actor:, force_stamp: false, now: Time.current)
        updates = manual_status_attributes(
          record: record,
          status: status,
          actor: actor,
          force_stamp: force_stamp,
          now: now
        )
        return record if updates.empty?

        record.update!(updates)
        record
      end

      # Canonical spaced-review transition shared by PracticeSheet reverse-tick settlement
      # and single-mistake manual review:
      # - passed: 0 -> 1 (+3d), 1 -> 2 (+7d), 2 -> 3 (+21d), 3 -> 4 mastered (nil)
      # - failed: 0..3 -> pending_correction (stage 0, nil), increments review_retry_count
      def apply_review_outcome!(record:, outcome:, actor:, today:, now:)
        stage_before = record.review_stage.to_i
        status_before = record.status

        if status_before == MistakeRecord::STATUS_MASTERED || stage_before >= MistakeRecord::REVIEW_STAGE_MASTERED
          raise DomainError.new(
            code: "mistake_not_in_review_queue",
            message: "已处于“巩固已通关”状态的错题不可再次复测或降级"
          )
        end

        if outcome == MistakeReviewEvent::OUTCOME_FAILED
          stage_after = MistakeRecord::REVIEW_STAGE_UNSCHEDULED
          status_after = MistakeRecord::STATUS_PENDING
          next_review_on = nil

          record.update!(
            status: status_after,
            review_stage: stage_after,
            next_review_on: next_review_on,
            review_retry_count: record.review_retry_count.to_i + 1,
            last_reviewed_at: now,
            status_updated_at: now,
            status_updated_by_user: actor,
            updated_by_user: actor
          )
        else
          stage_after, status_after, next_review_on = next_passed_state(stage_before: stage_before, today: today)

          record.update!(
            status: status_after,
            review_stage: stage_after,
            next_review_on: next_review_on,
            mastery_evidence_count: record.mastery_evidence_count.to_i + 1,
            last_reviewed_at: now,
            status_updated_at: now,
            status_updated_by_user: actor,
            updated_by_user: actor
          )
        end

        {
          record: record,
          outcome: outcome,
          stage_before: stage_before,
          stage_after: stage_after,
          status_before: status_before,
          status_after: status_after
        }
      end

      private

      def next_passed_state(stage_before:, today:)
        case stage_before
        when MistakeRecord::REVIEW_STAGE_UNSCHEDULED
          days = MistakeRecord::REVIEW_INTERVAL_DAYS.fetch(MistakeRecord::REVIEW_STAGE_DAY_3)
          [ MistakeRecord::REVIEW_STAGE_DAY_3, MistakeRecord::STATUS_CORRECTED, today + days.days ]
        when MistakeRecord::REVIEW_STAGE_DAY_3
          days = MistakeRecord::REVIEW_INTERVAL_DAYS.fetch(MistakeRecord::REVIEW_STAGE_DAY_7)
          [ MistakeRecord::REVIEW_STAGE_DAY_7, MistakeRecord::STATUS_CORRECTED, today + days.days ]
        when MistakeRecord::REVIEW_STAGE_DAY_7
          days = MistakeRecord::REVIEW_INTERVAL_DAYS.fetch(MistakeRecord::REVIEW_STAGE_DAY_21)
          [ MistakeRecord::REVIEW_STAGE_DAY_21, MistakeRecord::STATUS_CORRECTED, today + days.days ]
        when MistakeRecord::REVIEW_STAGE_DAY_21
          [ MistakeRecord::REVIEW_STAGE_MASTERED, MistakeRecord::STATUS_MASTERED, nil ]
        else
          raise DomainError.new(
            code: "mistake_not_in_review_queue",
            message: "该错题当前复测档位不可继续推进"
          )
        end
      end
    end
  end
end
