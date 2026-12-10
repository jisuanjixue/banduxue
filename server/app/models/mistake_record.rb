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

  belongs_to :campus
  belongs_to :student
  belongs_to :daily_report, optional: true
  belongs_to :daily_report_photo, optional: true
  belongs_to :mistake_extraction, optional: true
  belongs_to :source_media_asset, class_name: "MediaAsset", optional: true
  belongs_to :status_updated_by_user, class_name: "User"
  belongs_to :created_by_user, class_name: "User"
  belongs_to :updated_by_user, class_name: "User"

  before_validation :normalize_fields

  validates :recorded_date, presence: true
  validates :grade, numericality: { only_integer: true, in: 1..6 }
  validates :subject, inclusion: { in: SUBJECTS, message: "学科仅支持语文、数学或英语" }
  validates :question_summary, presence: true, length: { maximum: 600 }
  validates :cause_diagnosis, presence: true, length: { maximum: 500 }
  validates :status, inclusion: { in: STATUSES }
  validates :status_updated_at, presence: true
  validates :source, inclusion: { in: SOURCES }
  validate :validate_knowledge_tags

  scope :recent_first, -> { order(recorded_date: :desc, id: :desc) }
  scope :with_associations, -> {
    includes(:source_media_asset, :status_updated_by_user, :created_by_user, :updated_by_user, :daily_report)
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

  private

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
