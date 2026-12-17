module Students
  # Single declarative ownership manifest governing all 17 PostgreSQL tables that carry
  # both `student_id` and `campus_id` during same-brand cross-campus student transfers (ADR-0008).
  #
  # Must execute inside an open transaction after `student.lock!` and `student.update!(campus_id:)`:
  # - Migrates 7 mutable active-learning tables in dependency order (including unsettled
  #   PracticeSheets, active MistakeExtractions, and active-linked private MediaAssets)
  # - Preserves 10 append-only historical / billing / audit tables on the originating campus
  class CampusOwnershipManifest
    class TransactionRequiredError < StandardError; end
    class IncompleteManifestError < StandardError; end

    MIGRATE_TABLES = %w[
      mistake_records
      practice_sheets
      mistake_extractions
      media_assets
      student_knowledge_snapshots
      student_tutoring_profiles
      mistake_guide_cards
    ].freeze

    PRESERVE_TABLES = %w[
      attendance_records
      daily_reports
      growth_reports
      habit_point_ledgers
      mistake_review_batches
      mistake_review_events
      student_badges
      student_homework_tasks
      student_profile_feedbacks
      student_tutoring_profile_revisions
    ].freeze

    CLASSIFIED_TABLES = (MIGRATE_TABLES + PRESERVE_TABLES).freeze

    class << self
      # Atomically migrates all mutable active student state & active media to `to_campus_id`
      # and returns the frozen counts Hash persisted on StudentCampusTransfer#migrated_counts.
      def migrate_for_transfer!(student:, to_campus_id:, now: Time.current)
        if ActiveRecord::Base.connection.open_transactions.zero?
          raise TransactionRequiredError, "CampusOwnershipManifest.migrate_for_transfer! 必须在已开启的数据库事务内调用"
        end

        target_id = to_campus_id.to_i
        unless student.campus_id == target_id
          raise ArgumentError, "学员主档必须先更新至目标校区后再执行衍生表迁移"
        end

        # 1) Active unmastered MistakeRecords (plus active Review Queue tally).
        active_mistakes_scope = MistakeRecord.where(
          student_id: student.id,
          status: [ MistakeRecord::STATUS_PENDING, MistakeRecord::STATUS_CORRECTED ]
        )
        mistake_media_ids = active_mistakes_scope.where.not(source_media_asset_id: nil).pluck(:source_media_asset_id)
        migrated_active_mistakes = active_mistakes_scope.update_all(campus_id: target_id, updated_at: now)
        migrated_review_queue_count = MistakeRecord.where(student_id: student.id).active_in_review_queue.count

        # 2) Unsettled PracticeSheets (mastered_at IS NULL AND no settled MistakeReviewBatch).
        unsettled_sheets_scope = PracticeSheet
          .where(student_id: student.id, mastered_at: nil)
          .where("NOT EXISTS (SELECT 1 FROM mistake_review_batches WHERE mistake_review_batches.practice_sheet_id = practice_sheets.id)")
        sheet_media_ids = unsettled_sheets_scope.where.not(pdf_media_asset_id: nil).pluck(:pdf_media_asset_id)
        migrated_practice_sheets = unsettled_sheets_scope.update_all(campus_id: target_id, updated_at: now)

        # 3) Active / retryable MistakeExtractions.
        active_extractions_scope = MistakeExtraction.where(student_id: student.id).attention_needed_or_active
        extraction_media_ids = active_extractions_scope.where.not(media_asset_id: nil).pluck(:media_asset_id)
        migrated_extractions = active_extractions_scope.update_all(campus_id: target_id, updated_at: now)

        # 4) Active-linked private MediaAssets (historical DailyReport photos stay on originating campus).
        active_media_ids = (mistake_media_ids + sheet_media_ids + extraction_media_ids).compact.uniq
        migrated_media_assets =
          if active_media_ids.any?
            MediaAsset.where(student_id: student.id, id: active_media_ids).update_all(campus_id: target_id, updated_at: now)
          else
            0
          end

        # 5) L2 StudentKnowledgeSnapshots.
        migrated_snapshots = StudentKnowledgeSnapshot
          .where(student_id: student.id)
          .update_all(campus_id: target_id, updated_at: now)

        # 6) L3 dual-zone StudentTutoringProfile via `:system` write channel.
        migrated_profiles = 0
        profile = StudentTutoringProfile.lock.find_by(student_id: student.id)
        if profile.present?
          profile.reassign_campus!(target_id)
          migrated_profiles = 1
        end

        # 7) Unpublished MistakeGuideCards (`queued`, `generating`, `draft`, `ai_fallback`).
        migrated_unpublished_cards = MistakeGuideCard
          .where(student_id: student.id)
          .where.not(status: MistakeGuideCard::STATUS_PUBLISHED)
          .update_all(campus_id: target_id, updated_at: now)

        {
          active_mistakes_count: migrated_active_mistakes,
          active_review_queue_count: migrated_review_queue_count,
          active_practice_sheets_count: migrated_practice_sheets,
          active_extractions_count: migrated_extractions,
          active_media_assets_count: migrated_media_assets,
          l2_snapshots_count: migrated_snapshots,
          l3_profiles_count: migrated_profiles,
          unpublished_guide_cards_count: migrated_unpublished_cards,
          preserved_revisions_count: StudentTutoringProfileRevision.where(student_id: student.id).count,
          preserved_feedbacks_count: StudentProfileFeedback.where(student_id: student.id).count,
          preserved_review_events_count: MistakeReviewEvent.where(student_id: student.id).count
        }.freeze
      end

      # Introspects PostgreSQL schema so any new `(student_id, campus_id)` table added by future
      # migrations fails CI immediately unless explicitly classified here.
      def verify_schema_completeness!(connection: ActiveRecord::Base.connection)
        discovered = connection.tables.select do |table_name|
          cols = connection.columns(table_name).map(&:name)
          cols.include?("student_id") && cols.include?("campus_id")
        end

        missing = discovered - CLASSIFIED_TABLES
        stale = CLASSIFIED_TABLES - discovered
        return true if missing.empty? && stale.empty?

        parts = []
        parts << "未登记的转校表: #{missing.join(', ')}" if missing.any?
        parts << "清单中已失效的表: #{stale.join(', ')}" if stale.any?
        raise IncompleteManifestError, "Students::CampusOwnershipManifest 清单不完整（#{parts.join('；')}）"
      end
    end
  end
end
