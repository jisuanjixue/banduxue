require "securerandom"

# Electronic TrialPass voucher claimed by prospective parents for offline evening-care trials.
# Lifecycle: issued (已领取待到店) -> redeemed (已到店核销) -> converted (已报名转化).
# Carries immutable first-referrer attribution and conversion reward ledger snapshots.
class TrialPass < ApplicationRecord
  STATUS_ISSUED = "issued"
  STATUS_REDEEMED = "redeemed"
  STATUS_CONVERTED = "converted"
  STATUSES = [ STATUS_ISSUED, STATUS_REDEEMED, STATUS_CONVERTED ].freeze

  # Unambiguous uppercase alphanumeric alphabet (excludes 0/O/1/I) for human/QR verification.
  CODE_ALPHABET = %w[2 3 4 5 6 7 8 9 A B C D E F G H J K L M N P Q R S T U V W X Y Z].freeze
  DEFAULT_REFERRAL_EXTEND_DAYS = 7

  belongs_to :guest_lead
  belongs_to :user
  belongs_to :campus
  belongs_to :referrer_parent_user, class_name: "User", optional: true
  belongs_to :referrer_student, class_name: "Student", optional: true
  belongs_to :referrer_campus, class_name: "Campus", optional: true
  belongs_to :redeemed_by_user, class_name: "User", optional: true
  belongs_to :converted_by_user, class_name: "User", optional: true
  belongs_to :reward_habit_point_ledger, class_name: "HabitPointLedger", optional: true

  before_validation :normalize_fields
  before_validation :assign_verification_code, on: :create

  validates :phone_number,
    presence: true,
    format: { with: /\A1\d{10}\z/, message: "必须为有效 11 位大陆手机号" }
  validates :code, presence: true, uniqueness: true, length: { maximum: 20 }
  validates :child_nickname, presence: true, length: { maximum: 20 }
  validates :child_nickname_normalized, presence: true, length: { maximum: 20 }
  validates :school_name, presence: true, length: { maximum: 40 }
  validates :grade, numericality: { only_integer: true, in: 1..6 }
  validates :planned_visit_date, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :reward_extend_days, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 365 }
  validates :reward_habit_points, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 500 }
  validates :reward_note, length: { maximum: 160 }, allow_nil: true

  scope :recent_first, -> { order(created_at: :desc, id: :desc) }
  scope :with_associations, -> {
    includes(
      :guest_lead,
      :user,
      :campus,
      :referrer_parent_user,
      :referrer_campus,
      :redeemed_by_user,
      :converted_by_user,
      :reward_habit_point_ledger,
      referrer_student: :campus
    )
  }

  def self.normalize_child_nickname(raw)
    raw.to_s.strip.gsub(/\s+/, "").downcase
  end

  def self.generate_unique_code
    10.times do
      candidate = "TP#{Array.new(6) { CODE_ALPHABET[SecureRandom.random_number(CODE_ALPHABET.size)] }.join}"
      return candidate unless exists?(code: candidate)
    end
    "TP#{SecureRandom.alphanumeric(8).upcase}"
  end

  def issued?
    status == STATUS_ISSUED
  end

  def redeemed?
    status == STATUS_REDEEMED
  end

  def converted?
    status == STATUS_CONVERTED
  end

  def referred?
    referrer_parent_user_id.present?
  end

  def masked_phone
    return "" if phone_number.blank?

    "#{phone_number[0, 3]}****#{phone_number[-4, 4]}"
  end

  def status_label
    case status
    when STATUS_ISSUED then "已领取待到店"
    when STATUS_REDEEMED then "已到店核销"
    when STATUS_CONVERTED then "已报名转化"
    else status
    end
  end

  private

  def normalize_fields
    self.phone_number = User.normalize_phone(phone_number) if phone_number.present?
    self.child_nickname = child_nickname.to_s.strip
    self.child_nickname_normalized = self.class.normalize_child_nickname(child_nickname)
    self.school_name = school_name.to_s.strip
    self.code = code.to_s.strip.upcase if code.present?
    self.reward_note = reward_note.to_s.strip.presence
  end

  def assign_verification_code
    self.code = self.class.generate_unique_code if code.blank?
  end
end
