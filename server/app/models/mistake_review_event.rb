# Append-only L1 raw learning-memory fact ledger recording every spaced-review
# pass/fail outcome (from reverse-tick PracticeSheet settlement or single-mistake
# manual review). Strictly immutable once persisted: in-place UPDATE and DELETE raise
# ActiveRecord::ReadOnlyRecord.
class MistakeReviewEvent < ApplicationRecord
  include AppendOnlyRecord
  append_only_label "L1 复测审计事件"

  OUTCOME_PASSED = "passed"
  OUTCOME_FAILED = "failed"
  OUTCOMES = [ OUTCOME_PASSED, OUTCOME_FAILED ].freeze

  SOURCE_PRACTICE_SHEET = "practice_sheet"
  SOURCE_MANUAL = "manual"
  SOURCES = [ SOURCE_PRACTICE_SHEET, SOURCE_MANUAL ].freeze

  belongs_to :campus
  belongs_to :student
  belongs_to :mistake_record
  belongs_to :mistake_review_batch, optional: true
  belongs_to :practice_sheet, optional: true
  belongs_to :operator_user, class_name: "User"

  validates :stage_before, inclusion: { in: MistakeRecord::REVIEW_STAGES }
  validates :stage_after, inclusion: { in: MistakeRecord::REVIEW_STAGES }
  validates :status_before, inclusion: { in: MistakeRecord::STATUSES }
  validates :status_after, inclusion: { in: MistakeRecord::STATUSES }
  validates :outcome, inclusion: { in: OUTCOMES }
  validates :source, inclusion: { in: SOURCES }
  validates :recorded_at, presence: true

  scope :recent_first, -> { order(recorded_at: :desc, id: :desc) }
  scope :chronological, -> { order(recorded_at: :asc, id: :asc) }

  after_create :sync_l2_learning_memory_on_create

  private

  def sync_l2_learning_memory_on_create
    return if student.nil? || mistake_record.nil?

    Memory::LearningMemoryService.enqueue_or_sync_snapshot_buckets!(
      student: student,
      buckets: [ Memory::LearningMemoryService.knowledge_identity_for(mistake_record) ],
      now: recorded_at || Time.current
    )
  end
end
