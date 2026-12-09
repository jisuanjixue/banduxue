# Per-student daily homework progress, exemption override (for shared class items),
# custom personalized add-on tasks, and stopwatch/duration tracking.
class StudentHomeworkTask < ApplicationRecord
  KIND_SHARED = "shared"
  KIND_CUSTOM = "custom"
  KINDS = [ KIND_SHARED, KIND_CUSTOM ].freeze

  STATUS_NOT_STARTED = "not_started"
  STATUS_IN_PROGRESS = "in_progress"
  STATUS_COMPLETED = "completed"
  STATUS_CORRECTED = "corrected"
  STATUSES = [
    STATUS_NOT_STARTED,
    STATUS_IN_PROGRESS,
    STATUS_COMPLETED,
    STATUS_CORRECTED
  ].freeze

  COMPLETED_STATUSES = [ STATUS_COMPLETED, STATUS_CORRECTED ].freeze
  QUICK_DURATION_PRESETS = [ 10, 15, 20, 30, 45, 60 ].freeze
  MAX_DURATION_MINUTES = 600

  STATUS_LABELS = {
    STATUS_NOT_STARTED => "未开始",
    STATUS_IN_PROGRESS => "进行中",
    STATUS_COMPLETED => "已完成",
    STATUS_CORRECTED => "已订正"
  }.freeze

  belongs_to :campus
  belongs_to :student
  belongs_to :homework_item, optional: true
  belongs_to :created_by_user, class_name: "User"
  belongs_to :updated_by_user, class_name: "User"

  before_validation :normalize_fields

  validates :homework_date, presence: true
  validates :task_kind, inclusion: { in: KINDS }
  validates :subject, presence: true, length: { maximum: 30 }
  validates :title, presence: true, length: { maximum: 200 }
  validates :estimated_minutes, numericality: { only_integer: true, in: 1..180 }
  validates :status, inclusion: { in: STATUSES }
  validates :duration_minutes, numericality: { only_integer: true, in: 0..MAX_DURATION_MINUTES }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :homework_item_id, uniqueness: {
    scope: [ :student_id, :homework_date ],
    message: "该学员当日已存在该共享作业项进度记录"
  }, if: -> { homework_item_id.present? }
  validate :task_kind_matches_homework_item
  validate :student_belongs_to_campus

  scope :for_student_on, ->(student_id, date) {
    where(student_id: student_id, homework_date: date).order(position: :asc, id: :asc)
  }
  scope :running_timer, -> { where.not(timer_started_at: nil) }

  def shared?
    task_kind == KIND_SHARED
  end

  def custom?
    task_kind == KIND_CUSTOM
  end

  def timer_running?
    timer_started_at.present?
  end

  def completed_or_corrected?
    COMPLETED_STATUSES.include?(status)
  end

  def status_label
    return "今日免做" if exempt?

    STATUS_LABELS.fetch(status, status)
  end

  def elapsed_seconds_at(now: Time.current)
    return 0 unless timer_running?

    [ (now - timer_started_at).floor, 0 ].max
  end

  private

  def normalize_fields
    self.subject = subject.to_s.strip
    self.title = title.to_s.strip
  end

  def task_kind_matches_homework_item
    if shared? && homework_item_id.blank?
      errors.add(:homework_item_id, "日校同步作业项必须关联对应的学校作业条目")
    elsif custom? && homework_item_id.present?
      errors.add(:homework_item_id, "个性化加餐任务不能关联日校共享作业条目")
    end
  end

  def student_belongs_to_campus
    return if student.nil? || campus_id.blank?
    return if student.campus_id == campus_id

    errors.add(:student_id, "学员与所属校区不一致")
  end
end
