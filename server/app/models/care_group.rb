class CareGroup < ApplicationRecord
  belongs_to :campus
  belongs_to :lead_tutor_user, class_name: "User", optional: true

  before_validation :normalize_fields

  validates :name, presence: true, length: { maximum: 60 }
  validates :name, uniqueness: { scope: :campus_id, message: "该校区下已存在同名的晚托组" }
  validates :grade_band_description, length: { maximum: 120 }

  scope :ordered, -> { order(id: :asc) }

  private

  def normalize_fields
    self.name = name.to_s.strip
    self.grade_band_description = grade_band_description.to_s.strip
  end
end
