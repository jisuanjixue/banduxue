module Mistakes
  # Focused collaborator owning atomic reverse-tick PracticeSheet review settlement,
  # single-mistake manual review recording, and L1 immutable audit event persistence.
  # Exposed publicly via Mistakes::ReviewQueueService.
  class ReviewSettlement
    IN_CARE_REQUIRED_MESSAGE = "该学员当前未处于在托状态，暂不可提交复测结算或复测记录"

    class << self
      # Atomically settles a ready PracticeSheet using the reverse-tick model:
      # unflagged items advance along 3d -> 7d (+7d) -> 21d (+21d) -> mastered (stage 4),
      # while flagged `failed_mistake_ids` reset from any stage to `pending_correction` (stage 0).
      # Guarantees per-student idempotency via `(student_id, idempotency_key)` and appends
      # immutable L1 MistakeReviewBatch + MistakeReviewEvent records in one transaction.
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
        target_date = Input::IsoDate.parse!(today, default: Date.current, message: "复测结算日期格式无效，请使用 YYYY-MM-DD 格式")
        # Always enforce the real-time expiry guard against server clock (Date.current) so
        # caller-supplied backdated review_date params can never mutate an expired student.
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: IN_CARE_REQUIRED_MESSAGE,
          today: Date.current
        )

        normalized_key = normalize_idempotency_key!(idempotency_key)
        sheet = student.practice_sheets.find(sheet_id)
        ensure_sheet_ready!(sheet)

        sheet_source_ids = Array(sheet.source_mistake_ids).map(&:to_i).uniq
        target_ids, failed_ids = parse_and_validate_settlement_ids!(
          sheet_source_ids: sheet_source_ids,
          raw_mistake_ids: mistake_ids,
          raw_failed_ids: failed_mistake_ids
        )

        # Fast-path idempotent replay before checking settled state or acquiring row locks.
        existing_batch = MistakeReviewBatch.find_by(student_id: student.id, idempotency_key: normalized_key)
        if existing_batch.present?
          return build_replay_payload!(
            existing_batch: existing_batch,
            sheet: sheet,
            today: target_date
          )
        end

        ensure_sheet_unsettled!(sheet)

        now = Time.current
        batch = nil
        replay_batch = nil

        begin
          ActiveRecord::Base.transaction do
            # Lock the practice sheet first so concurrent settlements on the same sheet serialize cleanly.
            locked_sheet = PracticeSheet.lock.find(sheet.id)
            ensure_sheet_ready!(locked_sheet)

            # Re-check idempotency inside the lock to handle same-sheet concurrent retries cleanly.
            replay_batch = MistakeReviewBatch.find_by(student_id: student.id, idempotency_key: normalized_key)
            next if replay_batch.present?

            ensure_sheet_unsettled!(locked_sheet)

            records_by_id = student.mistake_records.where(id: target_ids).order(:id).lock.index_by(&:id)
            if records_by_id.size != target_ids.size
              raise DomainError.new(
                code: "invalid_mistake_selection",
                message: "部分关联错题记录不存在或不属于当前学员，整批复测结算已回滚"
              )
            end

            failed_set = failed_ids.each_with_object({}) { |id, h| h[id] = true }
            ordered_records = target_ids.map { |id| records_by_id.fetch(id) }

            # Already-mastered (stage 4) records must never be re-settled, demoted, or produce bogus 4 -> 4 L1 events.
            already_mastered_records, settleable_records = ordered_records.partition do |rec|
              rec.status == MistakeRecord::STATUS_MASTERED || rec.review_stage.to_i >= MistakeRecord::REVIEW_STAGE_MASTERED
            end

            if settleable_records.empty?
              raise DomainError.new(
                code: "no_settleable_mistakes",
                message: "所选错题均已处于“巩固已通关”状态，无需重复复测结算"
              )
            end

            transitions = []
            passed_count = 0
            failed_count = 0
            advanced_to_day_3_count = 0
            advanced_to_day_7_count = 0
            advanced_to_day_21_count = 0
            mastered_count = 0

            settleable_records.each do |record|
              outcome = failed_set[record.id] ? MistakeReviewEvent::OUTCOME_FAILED : MistakeReviewEvent::OUTCOME_PASSED
              transition = apply_review_transition!(
                record: record,
                outcome: outcome,
                actor: actor,
                today: target_date,
                now: now
              )
              transitions << transition

              if outcome == MistakeReviewEvent::OUTCOME_FAILED
                failed_count += 1
              else
                passed_count += 1
                case transition[:stage_after]
                when MistakeRecord::REVIEW_STAGE_DAY_3
                  advanced_to_day_3_count += 1
                when MistakeRecord::REVIEW_STAGE_DAY_7
                  advanced_to_day_7_count += 1
                when MistakeRecord::REVIEW_STAGE_DAY_21
                  advanced_to_day_21_count += 1
                when MistakeRecord::REVIEW_STAGE_MASTERED
                  mastered_count += 1
                end
              end
            end

            settleable_ids = settleable_records.map(&:id)
            summary = {
              total_count: settleable_records.size,
              passed_count: passed_count,
              advanced_to_day_3_count: advanced_to_day_3_count,
              advanced_to_day_7_count: advanced_to_day_7_count,
              advanced_to_day_21_count: advanced_to_day_21_count,
              mastered_count: mastered_count,
              failed_count: failed_count,
              skipped_mastered_count: already_mastered_records.size
            }

            batch = MistakeReviewBatch.create!(
              campus_id: student.campus_id,
              student_id: student.id,
              practice_sheet_id: locked_sheet.id,
              operator_user: actor,
              idempotency_key: normalized_key,
              total_count: summary[:total_count],
              passed_count: summary[:passed_count],
              failed_count: summary[:failed_count],
              mastered_count: summary[:mastered_count],
              summary_payload: summary.merge(
                mistake_ids: settleable_ids,
                failed_mistake_ids: settleable_ids & failed_ids,
                skipped_mastered_mistake_ids: already_mastered_records.map(&:id)
              ),
              settled_at: now
            )

            transitions.each do |transition|
              MistakeReviewEvent.create!(
                campus_id: student.campus_id,
                student_id: student.id,
                mistake_record_id: transition[:record].id,
                mistake_review_batch_id: batch.id,
                practice_sheet_id: locked_sheet.id,
                operator_user: actor,
                stage_before: transition[:stage_before],
                stage_after: transition[:stage_after],
                status_before: transition[:status_before],
                status_after: transition[:status_after],
                outcome: transition[:outcome],
                source: MistakeReviewEvent::SOURCE_PRACTICE_SHEET,
                recorded_at: now
              )
            end

            # Sync PracticeSheet#mastered_at stamp if all linked mistakes have now reached mastered.
            all_sheet_statuses = student.mistake_records.where(id: sheet_source_ids).pluck(:status)
            if all_sheet_statuses.any? && all_sheet_statuses.all? { |st| st == MistakeRecord::STATUS_MASTERED }
              locked_sheet.update!(mastered_at: locked_sheet.mastered_at || now, mastered_by_user: locked_sheet.mastered_by_user || actor)
            end

            Memory::LearningMemoryService.sync_snapshots_for_mistakes!(
              student: student,
              mistake_records: settleable_records,
              now: now
            )
          end
        rescue ActiveRecord::RecordNotUnique
          # Concurrent cross-request race on (student_id, idempotency_key): the failed transaction
          # rolled back cleanly, so look up the winning persisted batch and return an idempotent replay.
          replay_batch = MistakeReviewBatch.find_by!(student_id: student.id, idempotency_key: normalized_key)
        end

        if replay_batch.present?
          return build_replay_payload!(
            existing_batch: replay_batch,
            sheet: sheet,
            today: target_date
          )
        end

        build_settlement_payload(
          batch: batch,
          sheet_id: sheet.id,
          today: target_date,
          idempotent_replay: false
        )
      end

      # Records a single-mistake manual review pass/fail outside a PracticeSheet,
      # strictly permitting only mistakes actively in the Review Queue (corrected_on_site, stages 1..3).
      def record_manual_review!(access:, actor:, student_id:, mistake_id:, outcome:, today: Date.current)
        target_date = Input::IsoDate.parse!(today, default: Date.current, message: "复测日期格式无效，请使用 YYYY-MM-DD 格式")
        # Always enforce real-time expiry guard against server clock (Date.current).
        student = access.load_staff_student!(
          student_id,
          require_in_care: true,
          in_care_message: IN_CARE_REQUIRED_MESSAGE,
          today: Date.current
        )

        normalized_outcome = normalize_outcome!(outcome)
        now = Time.current
        record = nil
        event = nil

        ActiveRecord::Base.transaction do
          record = student.mistake_records.lock.find(mistake_id)
          unless record.status == MistakeRecord::STATUS_CORRECTED &&
                 record.review_stage.to_i.between?(MistakeRecord::REVIEW_STAGE_DAY_3, MistakeRecord::REVIEW_STAGE_DAY_21)
            raise DomainError.new(
              code: "mistake_not_in_review_queue",
              message: "仅处于“当场已订正”且在巩固复测队列（第 1–3 档）中的错题支持单题手动复测"
            )
          end

          transition = apply_review_transition!(
            record: record,
            outcome: normalized_outcome,
            actor: actor,
            today: target_date,
            now: now
          )

          event = MistakeReviewEvent.create!(
            campus_id: student.campus_id,
            student_id: student.id,
            mistake_record_id: record.id,
            mistake_review_batch_id: nil,
            practice_sheet_id: nil,
            operator_user: actor,
            stage_before: transition[:stage_before],
            stage_after: transition[:stage_after],
            status_before: transition[:status_before],
            status_after: transition[:status_after],
            outcome: normalized_outcome,
            source: MistakeReviewEvent::SOURCE_MANUAL,
            recorded_at: now
          )

          Memory::LearningMemoryService.sync_snapshots_for_mistake!(record, now: now)
        end

        reloaded_mistake = MistakeRecord.with_associations.find(record.id)
        reloaded_event = MistakeReviewEvent.includes(:operator_user).find(event.id)

        {
          mistake: Mistakes::Serializers.mistake(reloaded_mistake, audience: :staff, today: target_date),
          event: Mistakes::Serializers.review_event(reloaded_event)
        }
      end

      private

      # Canonical spaced-review transition state machine shared by PracticeSheet settlement
      # and single-mistake manual review:
      # - passed: stage 0 -> stage 1 (+3d), stage 1 -> stage 2 (+7d), stage 2 -> stage 3 (+21d),
      #           stage 3 -> stage 4 mastered (nil). Already-mastered records are strictly forbidden.
      # - failed: stages 0..3 -> status pending_correction, stage 0, next_review_on nil, review_retry_count += 1
      def apply_review_transition!(record:, outcome:, actor:, today:, now:)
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

      def build_replay_payload!(existing_batch:, sheet:, today:)
        if existing_batch.practice_sheet_id != sheet.id
          raise DomainError.new(
            code: "idempotency_key_conflict",
            message: "该复测结算幂等键已被其他巩固练习卷使用，请刷新后重新提交",
            http_status: :conflict
          )
        end

        build_settlement_payload(
          batch: existing_batch,
          sheet_id: sheet.id,
          today: today,
          idempotent_replay: true
        )
      end

      def build_settlement_payload(batch:, sheet_id:, today:, idempotent_replay:)
        reloaded_batch = MistakeReviewBatch.includes(:operator_user).find(batch.id)
        reloaded_sheet = PracticeSheet.with_associations.find(sheet_id)
        events = reloaded_batch.mistake_review_events
          .includes(:operator_user)
          .order(:id)
          .to_a

        event_mistake_ids = events.map(&:mistake_record_id)
        mistakes_by_id = MistakeRecord.with_associations.where(id: event_mistake_ids).index_by(&:id)
        updated_mistakes = event_mistake_ids.filter_map { |mid| mistakes_by_id[mid] }

        source_ids = Array(reloaded_sheet.source_mistake_ids).map(&:to_i)
        source_by_id = MistakeRecord
          .includes(mistake_guide_card: [ :updated_by_user, :approved_by_user ])
          .where(student_id: reloaded_sheet.student_id, id: source_ids)
          .index_by(&:id)
        source_mistakes = source_ids.filter_map { |mid| source_by_id[mid] }

        {
          batch: Mistakes::Serializers.review_batch(reloaded_batch),
          practice_sheet: PracticeSheets::Serializers.practice_sheet(
            reloaded_sheet,
            source_mistakes: source_mistakes,
            today: today,
            latest_review_batch: reloaded_batch
          ),
          summary: Mistakes::Serializers.review_batch_summary(reloaded_batch),
          events: events.map { |evt| Mistakes::Serializers.review_event(evt) },
          updated_mistakes: updated_mistakes.map { |m| Mistakes::Serializers.mistake(m, audience: :staff, today: today) },
          idempotent_replay: idempotent_replay
        }
      end

      def ensure_sheet_ready!(sheet)
        return if sheet.ready?

        raise DomainError.new(
          code: "sheet_not_ready",
          message: "仅已完成生成的巩固练习卷支持反向勾错批量结算"
        )
      end

      def ensure_sheet_unsettled!(sheet)
        return unless sheet.mistake_review_batches.exists?

        raise DomainError.new(
          code: "practice_sheet_already_settled",
          message: "该巩固练习卷已完成复测结算，无需重复结算",
          http_status: :conflict
        )
      end

      def normalize_idempotency_key!(raw_key)
        key = raw_key.to_s.strip
        if key.empty? || key.length > MistakeReviewBatch::MAX_IDEMPOTENCY_KEY_LENGTH
          raise DomainError.new(
            code: "invalid_idempotency_key",
            message: "请提供有效的复测结算幂等键（1 至 #{MistakeReviewBatch::MAX_IDEMPOTENCY_KEY_LENGTH} 个字符）"
          )
        end
        key
      end

      def normalize_outcome!(raw_outcome)
        outcome = raw_outcome.to_s.strip
        return outcome if MistakeReviewEvent::OUTCOMES.include?(outcome)

        raise DomainError.new(
          code: "invalid_review_outcome",
          message: "复测结果仅支持通过（passed）或仍错（failed）"
        )
      end

      def parse_and_validate_settlement_ids!(sheet_source_ids:, raw_mistake_ids:, raw_failed_ids:)
        failed_ids = parse_strict_id_array!(raw_failed_ids, field_label: "反向勾选的仍错错题列表")

        target_ids =
          if raw_mistake_ids.nil?
            sheet_source_ids
          else
            parsed = parse_strict_id_array!(raw_mistake_ids, field_label: "参与本次复测结算的错题列表")
            if parsed.empty?
              raise DomainError.new(
                code: "invalid_mistake_selection",
                message: "参与复测结算的错题列表不能为空，请至少包含 1 道本卷关联错题"
              )
            end
            parsed
          end

        if (target_ids - sheet_source_ids).any?
          raise DomainError.new(
            code: "invalid_mistake_selection",
            message: "包含不属于当前巩固练习卷的错题标识，整批复测结算已回滚"
          )
        end

        if (failed_ids - sheet_source_ids).any? || (failed_ids - target_ids).any?
          raise DomainError.new(
            code: "invalid_mistake_selection",
            message: "反向勾选包含不属于当前巩固练习卷的错题标识，整批复测结算已回滚"
          )
        end

        [ target_ids, failed_ids ]
      end

      # Strictly validates every ID in a caller-supplied mistake ID array without silently
      # dropping invalid entries (so illegal IDs always trigger 422 atomic rejection).
      def parse_strict_id_array!(raw_value, field_label:)
        return [] if raw_value.nil?

        unless raw_value.is_a?(Array)
          raise DomainError.new(
            code: "invalid_mistake_selection",
            message: "#{field_label}格式无效，须为错题编号数组"
          )
        end

        raw_value.map do |item|
          parsed =
            if item.is_a?(Integer)
              item
            elsif item.is_a?(String) && item.strip.match?(/\A\d+\z/)
              item.strip.to_i
            end

          if parsed.nil? || parsed <= 0
            raise DomainError.new(
              code: "invalid_mistake_selection",
              message: "#{field_label}包含无效的错题编号，整批复测结算已回滚"
            )
          end
          parsed
        end.uniq
      end
    end
  end
end
