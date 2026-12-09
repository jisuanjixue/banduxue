class CareGroup < ApplicationRecord
  belongs_to :campus
  belongs_to :lead_tutor_user, class_name: "User", optional: true
  has_many :students, dependent: :restrict_with_error

  before_validation :normalize_fields

  validates :name, presence: true, length: { maximum: 60 }
  validates :name, uniqueness: { scope: :campus_id, message: "该校区下已存在同名的晚托组" }
  validates :grade_band_description, length: { maximum: 120 }
  validate :lead_tutor_must_be_active_campus_tutor

  scope :ordered, -> { order(id: :asc) }

  private

  def normalize_fields
    self.name = name.to_s.strip
    self.grade_band_description = grade_band_description.to_s.strip
  end

  def lead_tutor_must_be_active_campus_tutor
    return if lead_tutor_user_id.blank?

    if lead_tutor_user.nil?
      errors.add(:lead_tutor_user_id, "所选主教辅导老师不存在")
      return
    end

    unless TutorAssignment.where(campus_id: campus_id, user_id: lead_tutor_user_id, active: true).exists?
      errors.add(:lead_tutor_user_id, "主教辅导老师必须是当前校区已启用的白名单辅导老师")
    end
  end
end
