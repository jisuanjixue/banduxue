# Append-only L1 raw learning-memory fact ledger recording every spaced-review
# pass/fail outcome (from reverse-tick PracticeSheet settlement or single-mistake
# manual review). Strictly immutable once persisted: in-place UPDATE and DELETE raise
# ActiveRecord::ReadOnlyRecord.
class MistakeReviewEvent < ApplicationRecord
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

  before_update :raise_immutable_record!, prepend: true
  before_destroy :raise_immutable_record!, prepend: true

  validates :stage_before, inclusion: { in: MistakeRecord::REVIEW_STAGES }
  validates :stage_after, inclusion: { in: MistakeRecord::REVIEW_STAGES }
  validates :status_before, inclusion: { in: MistakeRecord::STATUSES }
  validates :status_after, inclusion: { in: MistakeRecord::STATUSES }
  validates :outcome, inclusion: { in: OUTCOMES }
  validates :source, inclusion: { in: SOURCES }
  validates :recorded_at, presence: true

  scope :recent_first, -> { order(recorded_at: :desc, id: :desc) }
  scope :chronological, -> { order(recorded_at: :asc, id: :asc) }

  # Enforce strict append-only immutability on persisted L1 review events.
  def readonly?
    persisted?
  end

  def delete
    raise_immutable_record!
  end

  def self.update_all(*)
    raise ActiveRecord::ReadOnlyRecord, "L1 复测审计事件只增不改，禁止批量修改"
  end

  def self.delete_all(*)
    raise ActiveRecord::ReadOnlyRecord, "L1 复测审计事件只增不改，禁止批量删除"
  end

  private

  def raise_immutable_record!
    raise ActiveRecord::ReadOnlyRecord, "L1 复测审计事件只增不改，禁止原地修改或物理删除"
  end
end
