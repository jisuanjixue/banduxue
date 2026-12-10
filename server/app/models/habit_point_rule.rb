# Campus-configurable positive HabitPoints quick tag (e.g. "高效按时完成 +5").
class HabitPointRule < ApplicationRecord
  MAX_POINTS = 100

  belongs_to :campus

  before_validation :normalize_fields

  validates :label, presence: true, length: { maximum: 40 },
                    uniqueness: { scope: :campus_id, message: "本校区已存在同名的习惯积分标签" }
  validates :points, numericality: {
    only_integer: true,
    in: 1..MAX_POINTS,
    message: "单次习惯积分分值须在 1 至 #{MAX_POINTS} 分之间"
  }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :active, -> { where(active: true) }
  scope :ordered, -> { order(position: :asc, id: :asc) }

  private

  def normalize_fields
    self.label = label.to_s.strip
  end
end
