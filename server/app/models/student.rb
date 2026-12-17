class Student < ApplicationRecord
  IN_CARE = "in_care"
  EXPIRED = "expired"
  ARCHIVED = "archived"
  LIFECYCLE_STATUSES = [ IN_CARE, EXPIRED, ARCHIVED ].freeze
  EXPIRING_SOON_WINDOW_DAYS = 5

  belongs_to :campus
  belongs_to :school_class
  belongs_to :care_group
  has_many :parent_student_bindings, dependent: :destroy
  has_many :bound_parents, through: :parent_student_bindings, source: :user
  has_many :parent_binding_invitations, dependent: :destroy
  has_many :leave_requests, dependent: :destroy
  has_many :attendance_records, dependent: :destroy
  has_many :student_homework_tasks, dependent: :destroy
  has_many :daily_reports, dependent: :destroy
  has_many :mistake_extractions, dependent: :destroy
  has_many :mistake_records, dependent: :destroy
  has_many :mistake_guide_cards, dependent: :destroy
  has_many :mistake_review_batches, dependent: :restrict_with_exception
  has_many :mistake_review_events, dependent: :restrict_with_exception
  has_many :student_knowledge_snapshots, dependent: :destroy
  has_one :student_tutoring_profile, dependent: :destroy
  has_many :student_tutoring_profile_revisions, dependent: :restrict_with_exception
  has_many :student_profile_feedbacks, dependent: :restrict_with_exception
  has_many :practice_sheets, dependent: :destroy
  has_many :habit_point_ledgers, dependent: :destroy
  has_many :student_badges, dependent: :destroy
  has_many :growth_reports, dependent: :destroy
  has_many :student_campus_transfers, dependent: :restrict_with_exception

  before_validation :normalize_fields
  before_validation :sync_lifecycle_with_expiry_date
  after_save :sync_tutoring_profile_freeze_state, if: -> { saved_change_to_lifecycle_status? || saved_change_to_care_expires_on? }

  validates :full_name, presence: true, length: { maximum: 40 }
  validates :nickname, presence: true, length: { maximum: 20 }
  validates :grade, numericality: { only_integer: true, in: 1..6 }
  validates :care_expires_on, presence: true
  validates :lifecycle_status, inclusion: { in: LIFECYCLE_STATUSES }
  validate :campus_must_exist
  validate :school_class_belongs_to_campus
  validate :care_group_belongs_to_campus

  scope :ordered, ->(today: Date.current) {
    order_sql = sanitize_sql_array([
      "CASE WHEN lifecycle_status = ? THEN 2 WHEN lifecycle_status = ? AND care_expires_on >= ? THEN 0 ELSE 1 END",
      ARCHIVED, IN_CARE, today
    ])
    order(Arel.sql(order_sql), care_expires_on: :asc, id: :asc)
  }
  scope :in_care, ->(today: Date.current) {
    where(lifecycle_status: IN_CARE).where("care_expires_on >= ?", today)
  }
  scope :effectively_expired, ->(today: Date.current) {
    where(lifecycle_status: EXPIRED).or(
      where(lifecycle_status: IN_CARE).where("care_expires_on < ?", today)
    )
  }
  scope :archived, -> { where(lifecycle_status: ARCHIVED) }
  scope :by_effective_lifecycle, ->(status, today: Date.current) {
    case status.to_s
    when IN_CARE then in_care(today: today)
    when EXPIRED then effectively_expired(today: today)
    when ARCHIVED then archived
    else none
    end
  }
  scope :expiring_soon, ->(today: Date.current) {
    in_care(today: today).where(care_expires_on: today..(today + EXPIRING_SOON_WINDOW_DAYS.days))
  }
  scope :active_on_historical_date, ->(date) {
    end_of_target_day = Display::Formatting.end_of_day(date)
    where.not(lifecycle_status: ARCHIVED)
      .where("care_expires_on >= ?", date)
      .where("created_at <= ?", end_of_target_day)
  }

  # Idempotent batch sweep persisted by the scheduled daily Students::ExpirySweepJob.
  # Transitions overdue in-care students to expired AND stamps `frozen_at` on L3
  # StudentTutoringProfile rows for any expired/archived student without touching zone content.
  def self.refresh_expired_statuses!(today: Date.current)
    now = Time.current
    updated_count = where(lifecycle_status: IN_CARE)
      .where("care_expires_on < ?", today)
      .update_all(lifecycle_status: EXPIRED, updated_at: now)

    inactive_ids = effectively_expired(today: today).pluck(:id) + archived.pluck(:id)
    inactive_ids.uniq!
    if inactive_ids.any?
      StudentTutoringProfile.where(student_id: inactive_ids, frozen_at: nil).find_each do |profile|
        profile.freeze_profile!(at: now)
      end
    end

    updated_count
  end

  # Real-time effective lifecycle status: treats overdue in_care records as expired
  # immediately without requiring table-wide UPDATE sweeps on read paths.
  def effective_lifecycle_status(today: Date.current)
    return ARCHIVED if lifecycle_status == ARCHIVED
    return EXPIRED if care_expires_on.present? && care_expires_on < today

    lifecycle_status
  end

  def in_care_on?(today: Date.current)
    effective_lifecycle_status(today: today) == IN_CARE
  end

  def days_until_expiry(today: Date.current)
    return nil if care_expires_on.nil?

    (care_expires_on - today).to_i
  end

  def expiring_soon?(today: Date.current)
    return false unless in_care_on?(today: today)

    days = days_until_expiry(today: today)
    days.present? && days >= 0 && days <= EXPIRING_SOON_WINDOW_DAYS
  end

  def lifecycle_label(today: Date.current)
    case effective_lifecycle_status(today: today)
    when IN_CARE then "在托"
    when EXPIRED then "已到期"
    when ARCHIVED then "已归档"
    else lifecycle_status
    end
  end

  def renew!(extend_days: 30, target_date: nil, today: Date.current)
    if lifecycle_status == ARCHIVED
      errors.add(:lifecycle_status, "已归档学员请先恢复后再续期")
      raise ActiveRecord::RecordInvalid, self
    end

    new_date =
      if target_date.present?
        if target_date < today
          errors.add(:care_expires_on, "续期后的托管到期日不能早于今日")
          raise ActiveRecord::RecordInvalid, self
        end
        target_date
      else
        days = parse_extend_days!(extend_days)
        if days <= 0 || days > 3650
          errors.add(:care_expires_on, "续期天数需在 1 至 3650 天之间")
          raise ActiveRecord::RecordInvalid, self
        end
        base_date = in_care_on?(today: today) ? care_expires_on : today
        base_date + days.days
      end

    update!(care_expires_on: new_date, lifecycle_status: IN_CARE)
  end

  def archive!
    update!(lifecycle_status: ARCHIVED, archived_at: archived_at || Time.current)
  end

  private

  def sync_tutoring_profile_freeze_state
    profile = student_tutoring_profile
    return if profile.nil?

    if in_care_on?(today: Date.current)
      profile.unfreeze_profile! if profile.frozen_at.present?
    elsif profile.frozen_at.nil?
      profile.freeze_profile!(at: Time.current)
    end
  end

  def normalize_fields
    self.full_name = full_name.to_s.strip
    self.nickname = nickname.to_s.strip
  end

  def parse_extend_days!(raw_days)
    Integer(raw_days)
  rescue ArgumentError, TypeError
    errors.add(:care_expires_on, "请提供有效的续期天数或托管到期日期")
    raise ActiveRecord::RecordInvalid, self
  end

  def sync_lifecycle_with_expiry_date
    return if care_expires_on.nil?

    if lifecycle_status == ARCHIVED
      self.archived_at ||= Time.current
      return
    end

    self.archived_at = nil
    if new_record? || will_save_change_to_care_expires_on? || will_save_change_to_lifecycle_status?
      self.lifecycle_status = care_expires_on >= Date.current ? IN_CARE : EXPIRED
    end
  end

  def campus_must_exist
    return if campus_id.blank? || campus.present?

    errors.add(:campus_id, "所选校区不存在")
  end

  def school_class_belongs_to_campus
    return if school_class_id.blank?

    if school_class.nil?
      errors.add(:school_class_id, "所选日校班级不存在")
    elsif school_class.campus_id != campus_id
      errors.add(:school_class_id, "所选日校班级不属于当前校区")
    end
  end

  def care_group_belongs_to_campus
    return if care_group_id.blank?

    if care_group.nil?
      errors.add(:care_group_id, "所选晚托组不存在")
    elsif care_group.campus_id != campus_id
      errors.add(:care_group_id, "所选晚托组不属于当前校区")
    end
  end
end
