class LeaveRequest < ApplicationRecord
  ACTIVE = "active"
  CANCELLED = "cancelled"
  STATUSES = [ ACTIVE, CANCELLED ].freeze

  belongs_to :student
  belongs_to :requested_by_user, class_name: "User"
  belongs_to :cancelled_by_user, class_name: "User", optional: true

  before_validation :normalize_fields

  validates :attendance_date, presence: true
  validates :reason, presence: true, length: { minimum: 2, maximum: 200 }
  validates :status, inclusion: { in: STATUSES }

  scope :active, -> { where(status: ACTIVE) }
  scope :for_date, ->(date) { where(attendance_date: date) }
  scope :ordered, -> { order(created_at: :asc, id: :asc) }

  def active?
    status == ACTIVE
  end

  def cancelled?
    status == CANCELLED
  end

  private

  def normalize_fields
    self.reason = reason.to_s.strip
  end
end
