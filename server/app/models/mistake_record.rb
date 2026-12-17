# Individual student mistake item extracted from a homework/exercise photo or manually logged.
# Enforces the canonical 3-stage mastery state machine:
#   pending_correction (待订正) -> corrected_on_site (当场已订正) -> mastered (巩固已通关)
class MistakeRecord < ApplicationRecord
  SUBJECTS = %w[语文 数学 英语].freeze
  MAX_TAGS = 8
  MAX_TAG_LENGTH = 24

  STATUS_PENDING = "pending_correction"
  STATUS_CORRECTED = "corrected_on_site"
  STATUS_MASTERED = "mastered"
  STATUSES = [ STATUS_PENDING, STATUS_CORRECTED, STATUS_MASTERED ].freeze

  STATUS_LABELS = {
    STATUS_PENDING => "待订正",
    STATUS_CORRECTED => "当场已订正",
    STATUS_MASTERED => "巩固已通关"
  }.freeze

  NEXT_STATUS_MAP = {
    STATUS_PENDING => STATUS_CORRECTED,
    STATUS_CORRECTED => STATUS_MASTERED,
    STATUS_MASTERED => STATUS_PENDING
  }.freeze

  SOURCE_AI_VISION = "ai_vision"
  SOURCE_MANUAL = "manual"
  SOURCES = [ SOURCE_AI_VISION, SOURCE_MANUAL ].freeze

  # Spaced-review queue stages (3 / 7 / 21-day Review Queue).
  # Stage 0: not scheduled; Stages 1..3: active spaced review; Stage 4: verified mastered.
  REVIEW_STAGE_UNSCHEDULED = 0
  REVIEW_STAGE_DAY_3 = 1
  REVIEW_STAGE_DAY_7 = 2
  REVIEW_STAGE_DAY_21 = 3
  REVIEW_STAGE_MASTERED = 4
  REVIEW_STAGES = [
    REVIEW_STAGE_UNSCHEDULED,
    REVIEW_STAGE_DAY_3,
    REVIEW_STAGE_DAY_7,
    REVIEW_STAGE_DAY_21,
    REVIEW_STAGE_MASTERED
  ].freeze
  ACTIVE_REVIEW_STAGES = [
    REVIEW_STAGE_DAY_3,
    REVIEW_STAGE_DAY_7,
    REVIEW_STAGE_DAY_21
  ].freeze
  REVIEW_INTERVAL_DAYS = {
    REVIEW_STAGE_DAY_3 => 3,
    REVIEW_STAGE_DAY_7 => 7,
    REVIEW_STAGE_DAY_21 => 21
  }.freeze
  REVIEW_STAGE_LABELS = {
    REVIEW_STAGE_UNSCHEDULED => "未入复测队列",
    REVIEW_STAGE_DAY_3 => "待 3 天复测",
    REVIEW_STAGE_DAY_7 => "待 7 天复测",
    REVIEW_STAGE_DAY_21 => "待 21 天复测",
    REVIEW_STAGE_MASTERED => "巩固已通关"
  }.freeze

  L2_SYNC_COLUMNS = %w[subject knowledge_tags status review_stage recorded_date campus_id].freeze

  belongs_to :campus
  belongs_to :student
  belongs_to :daily_report, optional: true
  belongs_to :daily_report_photo, optional: true
  belongs_to :mistake_extraction, optional: true
  belongs_to :source_media_asset, class_name: "MediaAsset", optional: true
  belongs_to :status_updated_by_user, class_name: "User"
  belongs_to :created_by_user, class_name: "User"
  belongs_to :updated_by_user, class_name: "User"
  has_many :mistake_review_events, dependent: :restrict_with_exception
  has_one :mistake_guide_card, dependent: :destroy

  before_validation :normalize_fields
  after_save :sync_l2_learning_memory_on_save
  after_destroy :sync_l2_learning_memory_on_destroy

  validates :recorded_date, presence: true
  validates :grade, numericality: { only_integer: true, in: 1..6 }
  validates :subject, inclusion: { in: SUBJECTS, message: "学科仅支持语文、数学或英语" }
  validates :question_summary, presence: true, length: { maximum: 600 }
  validates :cause_diagnosis, presence: true, length: { maximum: 500 }
  validates :status, inclusion: { in: STATUSES }
  validates :status_updated_at, presence: true
  validates :source, inclusion: { in: SOURCES }
  validates :review_stage, inclusion: { in: REVIEW_STAGES }
  validates :review_retry_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :mastery_evidence_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validate :validate_knowledge_tags

  scope :recent_first, -> { order(recorded_date: :desc, id: :desc) }
  scope :with_associations, -> {
    includes(
      :source_media_asset,
      :status_updated_by_user,
      :created_by_user,
      :updated_by_user,
      :daily_report,
      mistake_guide_card: [ :updated_by_user, :approved_by_user ]
    )
  }
  # Hard DailyReport human-in-the-loop gate: mistakes extracted from an unsent DailyReport
  # photo remain hidden from parents until the report is confirmed & sent.
  scope :parent_visible, -> {
    left_outer_joins(:daily_report)
      .where("mistake_records.daily_report_id IS NULL OR daily_reports.status = ?", DailyReport::STATUS_SENT)
  }
  scope :with_knowledge_tag, ->(tag) {
    where("mistake_records.knowledge_tags @> ?", [ tag.to_s.strip ].to_json)
  }
  # Active spaced-review scopes (only corrected_on_site mistakes carrying a scheduled date).
  scope :active_in_review_queue, -> {
    where(status: STATUS_CORRECTED, review_stage: ACTIVE_REVIEW_STAGES).where.not(next_review_on: nil)
  }
  scope :due_for_review, ->(on_date = Date.current) {
    active_in_review_queue.where("mistake_records.next_review_on <= ?", on_date)
  }
  scope :overdue_for_review, ->(on_date = Date.current) {
    active_in_review_queue.where("mistake_records.next_review_on < ?", on_date)
  }
  scope :due_today_for_review, ->(on_date = Date.current) {
    active_in_review_queue.where(next_review_on: on_date)
  }
  scope :ordered_for_due_review, -> {
    order(next_review_on: :asc, review_stage: :asc, id: :asc)
  }

  def self.normalize_subject(raw)
    text = raw.to_s.strip
    return text if SUBJECTS.include?(text)
    return "数学" if text.include?("数")
    return "英语" if text.include?("英")
    return "语文" if text.include?("语")

    nil
  end

  def self.sanitize_tags(raw_tags)
    list =
      case raw_tags
      when String
        raw_tags.split(/[,，、;\n]+/)
      when Array
        raw_tags
      else
        []
      end

    list.map { |t| t.to_s.strip.slice(0, MAX_TAG_LENGTH) }
      .reject(&:blank?)
      .uniq
      .first(MAX_TAGS)
  end

  def self.status_label_for(status)
    STATUS_LABELS.fetch(status.to_s, status.to_s)
  end

  def status_label
    self.class.status_label_for(status)
  end

  def next_status
    NEXT_STATUS_MAP.fetch(status.to_s, STATUS_PENDING)
  end

  def next_status_label
    case status
    when STATUS_PENDING then "推进为：当场已订正"
    when STATUS_CORRECTED then "推进为：巩固已通关"
    else "重置为待订正"
    end
  end

  def source_label
    source == SOURCE_MANUAL ? "老师手动补录" : "AI 识题切分"
  end

  def active_review_scheduled?
    status == STATUS_CORRECTED && ACTIVE_REVIEW_STAGES.include?(review_stage.to_i) && next_review_on.present?
  end

  def review_due?(on_date = Date.current)
    active_review_scheduled? && next_review_on <= on_date
  end

  def review_overdue?(on_date = Date.current)
    active_review_scheduled? && next_review_on < on_date
  end

  def review_due_today?(on_date = Date.current)
    active_review_scheduled? && next_review_on == on_date
  end

  def overdue_days(on_date = Date.current)
    return 0 unless review_overdue?(on_date)

    (on_date - next_review_on).to_i
  end

  def review_stage_label
    REVIEW_STAGE_LABELS.fetch(review_stage.to_i, REVIEW_STAGE_LABELS[REVIEW_STAGE_UNSCHEDULED])
  end

  # Canonical deterministic urgency sort key for due/overdue review mistakes:
  # oldest scheduled next_review_on first (longest overdue), then lowest stage, then id.
  def due_review_sort_key
    [ next_review_on, review_stage.to_i, id ]
  end

  # Single authoritative server label describing the next spaced-review stage upon passing.
  def next_pass_stage_label
    return "已巩固已通关" if status == STATUS_MASTERED || review_stage.to_i >= REVIEW_STAGE_MASTERED

    case review_stage.to_i
    when REVIEW_STAGE_UNSCHEDULED then "复测通过 · 进 3 天档"
    when REVIEW_STAGE_DAY_3 then "复测通过 · 进 7 天档"
    when REVIEW_STAGE_DAY_7 then "复测通过 · 进 21 天档"
    else "复测通过 · 晋级通关"
    end
  end

  def review_interval_days
    REVIEW_INTERVAL_DAYS[review_stage.to_i]
  end

  def review_state(on_date = Date.current)
    return "mastered" if status == STATUS_MASTERED
    return "overdue" if review_overdue?(on_date)
    return "due_today" if review_due_today?(on_date)
    return "upcoming" if active_review_scheduled?

    "unscheduled"
  end

  # Gentle, anxiety-free progress wording for Parent Mistake Book (omits overdue countdowns).
  def parent_progress_label
    case status
    when STATUS_MASTERED then "巩固已通关"
    when STATUS_CORRECTED then active_review_scheduled? ? "已订正 · 待复测验证" : "当场已订正"
    else "待订正"
    end
  end

  private

  def sync_l2_learning_memory_on_save
    return unless previously_new_record? || (saved_changes.keys & L2_SYNC_COLUMNS).any?
    return if student.nil?

    buckets = [ Memory::LearningMemoryService.knowledge_identity_for(self) ]
    if saved_change_to_subject? || saved_change_to_knowledge_tags?
      prev_subject = saved_change_to_subject? ? subject_before_last_save : subject
      prev_tags = saved_change_to_knowledge_tags? ? knowledge_tags_before_last_save : knowledge_tags
      buckets << Memory::LearningMemoryService.extract_knowledge_identity(
        subject: prev_subject.presence || subject,
        knowledge_tags: prev_tags || knowledge_tags
      )
    end

    Memory::LearningMemoryService.enqueue_or_sync_snapshot_buckets!(
      student: student,
      buckets: buckets,
      now: updated_at || Time.current
    )
  end

  def sync_l2_learning_memory_on_destroy
    return if student.nil? || student.destroyed? || destroyed_by_association&.active_record == Student

    Memory::LearningMemoryService.enqueue_or_sync_snapshot_buckets!(
      student: student,
      buckets: [ Memory::LearningMemoryService.knowledge_identity_for(self) ]
    )
  end

  def normalize_fields
    self.subject = subject.to_s.strip
    self.question_summary = question_summary.to_s.strip
    self.cause_diagnosis = cause_diagnosis.to_s.strip
    self.knowledge_tags = self.class.sanitize_tags(knowledge_tags)
    self.status_updated_at ||= Time.current
  end

  def validate_knowledge_tags
    if !knowledge_tags.is_a?(Array) || knowledge_tags.empty?
      errors.add(:knowledge_tags, "请至少填写 1 个小学知识点标签")
    elsif knowledge_tags.size > MAX_TAGS
      errors.add(:knowledge_tags, "知识点标签最多填写 #{MAX_TAGS} 个")
    end
  end
end
