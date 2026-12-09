class TutorAssignment < ApplicationRecord
  belongs_to :user
  belongs_to :campus
  belongs_to :care_group, optional: true

  before_validation :normalize_fields

  validates :tutor_name, presence: true, length: { maximum: 40 }
  validates :phone_number,
    presence: true,
    format: { with: /\A1\d{10}\z/, message: "必须为有效 11 位大陆手机号" },
    uniqueness: { scope: :campus_id, message: "该手机号已加入本校区辅导老师白名单" }
  validate :care_group_belongs_to_campus

  scope :active, -> { where(active: true) }
  scope :ordered, -> { order(active: :desc, id: :asc) }

  private

  def normalize_fields
    self.tutor_name = tutor_name.to_s.strip
    self.phone_number = User.normalize_phone(phone_number)
  end

  def care_group_belongs_to_campus
    return if care_group_id.blank?

    if care_group.nil?
      errors.add(:care_group_id, "所选晚托组不存在")
      return
    end

    return if care_group.campus_id == campus_id

    errors.add(:care_group_id, "所选晚托组不属于当前校区")
  end
end
