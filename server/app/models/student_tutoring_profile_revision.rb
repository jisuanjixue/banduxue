# Strictly append-only immutable audit log recording every manual notes edit on a
# StudentTutoringProfile. Persisted revisions reject UPDATE and DELETE at the model layer.
class StudentTutoringProfileRevision < ApplicationRecord
  include AppendOnlyRecord
  append_only_label "人工固定备注修订审计记录"

  MAX_CHANGE_REASON_LENGTH = 120

  belongs_to :campus
  belongs_to :student
  belongs_to :student_tutoring_profile
  belongs_to :editor_user, class_name: "User"

  validates :lock_version_before, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :lock_version_after, numericality: { only_integer: true, greater_than: 0 }
  validates :change_reason, length: { maximum: MAX_CHANGE_REASON_LENGTH }, allow_nil: true
  validates :recorded_at, presence: true

  scope :recent_first, -> { order(recorded_at: :desc, id: :desc) }
end
