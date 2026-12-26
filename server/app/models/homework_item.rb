# Single subject task entry inside a SchoolClass's daily SchoolHomeworkList.
class HomeworkItem < ApplicationRecord
  SOURCE_MANUAL = "manual"
  SOURCE_AI_OCR = "ai_ocr"
  SOURCES = [ SOURCE_MANUAL, SOURCE_AI_OCR ].freeze
  SUBJECT_PRESETS = %w[语文 数学 英语 科学 习惯与阅读 其他].freeze
  ESTIMATED_MINUTES_RANGE = (1..180).freeze

  belongs_to :school_homework_list
  belongs_to :created_by_user, class_name: "User"
  has_many :student_homework_tasks, dependent: :destroy

  before_validation :normalize_fields

  validates :subject, presence: true, length: { maximum: 30 }
  validates :title, presence: true, length: { maximum: 200 }
  validates :estimated_minutes, numericality: {
    only_integer: true,
    greater_than_or_equal_to: ESTIMATED_MINUTES_RANGE.begin,
    less_than_or_equal_to: ESTIMATED_MINUTES_RANGE.end
  }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :source, inclusion: { in: SOURCES }

  scope :ordered, -> { order(position: :asc, id: :asc) }

  # Single authoritative parser for homework estimated_minutes across SchoolListManager
  # and StudentTaskManager so range and error-code rules never drift.
  def self.parse_estimated_minutes!(raw_value, default: 20)
    minutes = Integer(raw_value.presence || default)
    unless ESTIMATED_MINUTES_RANGE.include?(minutes)
      raise DomainError.new(
        code: "invalid_estimated_minutes",
        message: "预计耗时需在 #{ESTIMATED_MINUTES_RANGE.begin} 至 #{ESTIMATED_MINUTES_RANGE.end} 分钟之间"
      )
    end

    minutes
  rescue ArgumentError, TypeError
    raise DomainError.new(code: "invalid_estimated_minutes", message: "请输入有效的预计耗时分钟数")
  end

  private

  def normalize_fields
    self.subject = subject.to_s.strip
    self.title = title.to_s.strip
  end
end
