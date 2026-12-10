# Campus-configurable milestone Honor Badge unlocked automatically when a student's
# cumulative positive earned HabitPoints reaches `required_total_points`.
class HonorBadge < ApplicationRecord
  ICON_KEYS = %w[award sparkles bookOpen shield check heart].freeze
  MAX_THRESHOLD = 100_000

  belongs_to :campus
  has_many :student_badges, dependent: :nullify

  before_validation :normalize_fields

  validates :name, presence: true, length: { maximum: 40 },
                   uniqueness: { scope: :campus_id, message: "本校区已存在同名的荣誉勋章" }
  validates :icon_key, inclusion: { in: ICON_KEYS, message: "不支持的荣誉勋章图标标识" }
  validates :required_total_points, numericality: {
    only_integer: true,
    in: 1..MAX_THRESHOLD,
    message: "解锁所需累计正积分须为正整数"
  }
  validates :description, length: { maximum: 120 }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :active, -> { where(active: true) }
  scope :ordered, -> { order(required_total_points: :asc, position: :asc, id: :asc) }

  private

  def normalize_fields
    self.name = name.to_s.strip
    self.icon_key = icon_key.to_s.strip.presence || "award"
    self.description = description.to_s.strip
    if description.blank? && required_total_points.to_i.positive?
      self.description = "累计获得 #{required_total_points} 习惯积分"
    end
  end
end
