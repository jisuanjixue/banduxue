# Prospective parent lead keyed uniquely by normalized 11-digit mainland phone number.
# Enforces the strict cross-device 2-run free GuestDiagnosis quota and locks the first
# valid bound-parent referral attribution so subsequent logins cannot overwrite it.
class GuestLead < ApplicationRecord
  FREE_DIAGNOSIS_QUOTA = 2
  MAX_TOTAL_DIAGNOSIS_ATTEMPTS = 5

  belongs_to :user, optional: true
  belongs_to :referrer_parent_user, class_name: "User", optional: true
  belongs_to :referrer_student, class_name: "Student", optional: true
  belongs_to :referrer_campus, class_name: "Campus", optional: true

  has_many :guest_diagnoses, dependent: :destroy
  has_many :trial_passes, dependent: :destroy

  before_validation :normalize_phone_number

  validates :phone_number,
    presence: true,
    uniqueness: true,
    format: { with: /\A1\d{10}\z/, message: "必须为有效 11 位大陆手机号" }
  validates :diagnosis_used_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :diagnosis_quota_limit, numericality: { only_integer: true, greater_than: 0 }
  validates :latest_grade, inclusion: { in: 1..6 }, allow_nil: true
  validates :authorized_at, presence: true

  scope :recent_activity_first, -> {
    order(Arel.sql("COALESCE(last_diagnosed_at, authorized_at) DESC, id DESC"))
  }
  scope :with_associations, -> {
    includes(
      :user,
      :referrer_parent_user,
      :referrer_campus,
      referrer_student: :campus,
      guest_diagnoses: { media_asset: { file_attachment: :blob } }
    )
  }

  def remaining_quota
    [ diagnosis_quota_limit - diagnosis_used_count, 0 ].max
  end

  def quota_exhausted?
    remaining_quota <= 0
  end

  def referred?
    referrer_parent_user_id.present?
  end

  def masked_phone
    return "" if phone_number.blank?

    "#{phone_number[0, 3]}****#{phone_number[-4, 4]}"
  end

  private

  def normalize_phone_number
    self.phone_number = User.normalize_phone(phone_number) if phone_number.present?
  end
end
