# Records a Student's unlocked HonorBadge along with unlock date and snapshot metadata.
# Unlocked badges are permanent and are never revoked by offline HabitPoints redemptions.
class StudentBadge < ApplicationRecord
  belongs_to :campus
  belongs_to :student
  belongs_to :honor_badge, optional: true
  belongs_to :source_ledger, class_name: "HabitPointLedger", optional: true

  validates :badge_name_snapshot, presence: true, length: { maximum: 40 }
  validates :badge_icon_key_snapshot, presence: true, length: { maximum: 30 }
  validates :required_total_points_snapshot, numericality: { only_integer: true, greater_than: 0 }
  validates :earned_total_points_at_unlock, numericality: { only_integer: true, greater_than: 0 }
  validates :unlocked_on, presence: true
  validates :unlocked_at, presence: true

  scope :ordered, -> { order(required_total_points_snapshot: :asc, unlocked_at: :asc, id: :asc) }
end
