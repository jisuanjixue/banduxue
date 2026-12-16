# Append-only settlement audit batch recording a single idempotent reverse-tick
# PracticeSheet review settlement transaction. Once inserted, settled batches are
# strictly immutable and cannot be updated or deleted in place.
class MistakeReviewBatch < ApplicationRecord
  MAX_IDEMPOTENCY_KEY_LENGTH = 120

  belongs_to :campus
  belongs_to :student
  belongs_to :practice_sheet, optional: true
  belongs_to :operator_user, class_name: "User"
  has_many :mistake_review_events, dependent: :restrict_with_exception

  before_validation :normalize_fields
  before_update :raise_immutable_record!, prepend: true
  before_destroy :raise_immutable_record!, prepend: true

  validates :idempotency_key,
    presence: true,
    length: { maximum: MAX_IDEMPOTENCY_KEY_LENGTH },
    uniqueness: { scope: :student_id }
  validates :total_count, :passed_count, :failed_count, :mastered_count,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :settled_at, presence: true

  scope :recent_first, -> { order(settled_at: :desc, id: :desc) }

  # Enforce strict append-only immutability on persisted settlement batches.
  def readonly?
    persisted?
  end

  def delete
    raise_immutable_record!
  end

  def self.update_all(*)
    raise ActiveRecord::ReadOnlyRecord, "L1 复测结算批次只增不改，禁止批量修改"
  end

  def self.delete_all(*)
    raise ActiveRecord::ReadOnlyRecord, "L1 复测结算批次只增不改，禁止批量删除"
  end

  private

  def normalize_fields
    self.idempotency_key = idempotency_key.to_s.strip
  end

  def raise_immutable_record!
    raise ActiveRecord::ReadOnlyRecord, "L1 复测结算批次只增不改，禁止原地修改或物理删除"
  end
end
