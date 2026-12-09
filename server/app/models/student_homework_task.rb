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

  STATUS_OPTIONS = STATUSES.map { |key| { key: key, label: STATUS_LABELS.fetch(key) } }.freeze

  def self.status_label_for(status, exempt: false)
    return "今日免做" if exempt

    STATUS_LABELS.fetch(status.to_s, status.to_s)
  end

  def self.next_status_transition(status)
    case status.to_s
    when STATUS_COMPLETED
      { next_status: STATUS_CORRECTED, label: "标记已订正" }
    when STATUS_CORRECTED
      { next_status: STATUS_NOT_STARTED, label: "重置未开始" }
    else
      { next_status: STATUS_COMPLETED, label: "标记完成" }
    end
  end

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
    self.class.status_label_for(status, exempt: exempt?)
  end

  def elapsed_seconds_at(now: Time.current)
    return 0 unless timer_running?

    [ (now - timer_started_at).floor, 0 ].max
  end

  def apply_progress!(actor:, status: nil, duration_minutes: nil, exempt: nil, now: Time.current)
    attrs = { updated_by_user: actor }
    next_exempt = exempt.nil? ? exempt? : ActiveModel::Type::Boolean.new.cast(exempt)

    unless exempt.nil?
      if next_exempt && custom?
        raise DomainError.new(
          code: "custom_task_cannot_exempt",
          message: "个性化加餐任务如需取消请直接移除，无需标记“今日免做”"
        )
      end
      attrs[:exempt] = next_exempt
      attrs[:timer_started_at] = nil if next_exempt
    end

    if next_exempt && (!duration_minutes.nil? || status.present?)
      raise DomainError.new(
        code: "task_exempt",
        message: "已标记“今日免做”的作业不可记录耗时或状态，请先恢复辅导状态"
      )
    end

    if status.present?
      status_str = status.to_s.strip
      unless STATUSES.include?(status_str)
        raise DomainError.new(
          code: "invalid_task_status",
          message: "无效的作业完成状态，仅支持未开始、进行中、已完成或已订正"
        )
      end
      attrs[:status] = status_str
      # If completing a task while its stopwatch is running (and no explicit duration override),
      # bank elapsed seconds cleanly and stop the stopwatch so no phantom time accumulates.
      if COMPLETED_STATUSES.include?(status_str) && duration_minutes.nil? && timer_running?
        banked = compute_banked_duration(now: now)
        attrs[:duration_minutes] = banked[:next_duration]
        attrs[:timer_started_at] = nil
      end
    end

    unless duration_minutes.nil?
      parsed_minutes = parse_duration_minutes!(duration_minutes)
      attrs[:duration_minutes] = parsed_minutes
      # Explicit quick-duration override stops any running stopwatch to prevent double-counting.
      attrs[:timer_started_at] = nil
      if status.blank? && parsed_minutes.positive? && self.status == STATUS_NOT_STARTED
        attrs[:status] = STATUS_IN_PROGRESS
      end
    end

    update!(attrs)
  end

  def bank_running_timer!(actor:, now: Time.current, mark_completed: false)
    banked = compute_banked_duration(now: now)
    attrs = {
      duration_minutes: banked[:next_duration],
      timer_started_at: nil,
      updated_by_user: actor
    }
    if mark_completed
      attrs[:status] = STATUS_COMPLETED
    elsif status == STATUS_NOT_STARTED
      attrs[:status] = STATUS_IN_PROGRESS
    end

    update!(attrs)
    { elapsed_seconds: banked[:elapsed_seconds], added_minutes: banked[:added_minutes] }
  end

  private

  def compute_banked_duration(now:)
    elapsed_seconds = [ (now - timer_started_at).round, 1 ].max
    added_minutes = [ (elapsed_seconds / 60.0).ceil, 1 ].max
    next_duration = [ duration_minutes + added_minutes, MAX_DURATION_MINUTES ].min
    { elapsed_seconds: elapsed_seconds, added_minutes: added_minutes, next_duration: next_duration }
  end

  def parse_duration_minutes!(raw)
    val = Integer(raw)
    unless (0..MAX_DURATION_MINUTES).include?(val)
      raise DomainError.new(
        code: "invalid_duration_minutes",
        message: "作业耗时需在 0 至 #{MAX_DURATION_MINUTES} 分钟之间"
      )
    end
    val
  rescue ArgumentError, TypeError
    raise DomainError.new(
      code: "invalid_duration_minutes",
      message: "作业耗时需在 0 至 #{MAX_DURATION_MINUTES} 分钟之间"
    )
  end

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
