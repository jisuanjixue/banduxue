# Immutable HabitPoints ledger entry recording:
# - `daily_report_award` (positive points atomically awarded on DailyReport human confirm_send)
# - `referral_reward` (positive points awarded when a referred TrialPass converts to enrollment)
# - `offline_redemption` (negative points deducted when redeeming physical rewards at the campus)
class HabitPointLedger < ApplicationRecord
  TYPE_DAILY_REPORT_AWARD = "daily_report_award"
  TYPE_REFERRAL_REWARD = "referral_reward"
  TYPE_OFFLINE_REDEMPTION = "offline_redemption"
  ENTRY_TYPES = [ TYPE_DAILY_REPORT_AWARD, TYPE_REFERRAL_REWARD, TYPE_OFFLINE_REDEMPTION ].freeze

  belongs_to :campus
  belongs_to :student
  belongs_to :daily_report, optional: true
  belongs_to :operator_user, class_name: "User"
  has_many :unlocked_student_badges, class_name: "StudentBadge", foreign_key: :source_ledger_id, dependent: :nullify

  validates :entry_type, inclusion: { in: ENTRY_TYPES }
  validates :points_delta, numericality: { only_integer: true, other_than: 0 }
  validates :balance_after, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :title, presence: true, length: { maximum: 140 }
  validates :reward_name, length: { maximum: 80 }, allow_nil: true

  scope :recent_first, -> { order(created_at: :desc, id: :desc) }
  scope :with_associations, -> { includes(:operator_user, :daily_report) }
end
