class Campus < ApplicationRecord
  STATUSES = %w[open closed].freeze

  has_many :school_classes, dependent: :destroy
  has_many :care_groups, dependent: :destroy
  has_many :tutor_assignments, dependent: :destroy
  has_many :students, dependent: :destroy
  has_many :habit_point_rules, dependent: :destroy
  has_many :honor_badges, dependent: :destroy
  has_many :trial_passes, dependent: :restrict_with_error

  before_validation :normalize_fields

  validates :name, presence: true, length: { maximum: 60 }
  validates :address, length: { maximum: 120 }
  validates :contact_phone,
    length: { maximum: 30 },
    format: { with: /\A[\d\-\+\s()]*\z/, message: "联系电话仅支持数字、横杠、括号或空格" }
  validates :status, inclusion: { in: STATUSES }

  scope :ordered, -> { order(id: :asc) }

  private

  def normalize_fields
    self.name = name.to_s.strip
    self.address = address.to_s.strip
    self.contact_phone = contact_phone.to_s.strip
  end
end
