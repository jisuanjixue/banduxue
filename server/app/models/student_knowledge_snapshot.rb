# L2 knowledge mastery projection aggregated per (student_id, subject, knowledge_code).
# Incrementally refreshed whenever MistakeRecords are created/updated or spaced-review
# events are settled, binding traceable L1 mistake and review-event IDs.
class StudentKnowledgeSnapshot < ApplicationRecord
  belongs_to :campus
  belongs_to :student

  validates :subject, inclusion: { in: MistakeRecord::SUBJECTS }
  validates :knowledge_code, presence: true, length: { maximum: 80 },
    uniqueness: { scope: [ :student_id, :subject ] }
  validates :knowledge_label, presence: true, length: { maximum: 64 }
  validates :total_mistakes_count, :review_pass_count, :review_fail_count,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :mastery_score, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :last_evaluated_at, presence: true

  scope :weakest_first, -> { order(mastery_score: :asc, total_mistakes_count: :desc, id: :asc) }
  scope :recent_within, ->(days, as_of: Time.current) { where("last_evaluated_at >= ?", as_of - days.days) }
end
