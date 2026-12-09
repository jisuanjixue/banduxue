class AttendanceRecord < ApplicationRecord
  PENDING = "pending"
  ARRIVED = "arrived"
  DEPARTED = "departed"
  STATUSES = [ PENDING, ARRIVED, DEPARTED ].freeze

  belongs_to :student
  belongs_to :campus
  belongs_to :care_group
  belongs_to :arrived_by_user, class_name: "User", optional: true
  belongs_to :departed_by_user, class_name: "User", optional: true
  belongs_to :operator_user, class_name: "User", optional: true

  validates :attendance_date, presence: true
  validates :status, inclusion: { in: STATUSES }

  scope :for_date, ->(date) { where(attendance_date: date) }

  def arrived_or_departed?
    status == ARRIVED || status == DEPARTED
  end

  def arrived?
    status == ARRIVED
  end

  def departed?
    status == DEPARTED
  end
end
