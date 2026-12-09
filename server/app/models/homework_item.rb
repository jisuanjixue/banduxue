# Single subject task entry inside a SchoolClass's daily SchoolHomeworkList.
class HomeworkItem < ApplicationRecord
  SOURCE_MANUAL = "manual"
  SOURCE_AI_OCR = "ai_ocr"
  SOURCES = [ SOURCE_MANUAL, SOURCE_AI_OCR ].freeze
  SUBJECT_PRESETS = %w[语文 数学 英语 科学 习惯与阅读 其他].freeze

  belongs_to :school_homework_list
  belongs_to :created_by_user, class_name: "User"
  has_many :student_homework_tasks, dependent: :destroy

  before_validation :normalize_fields

  validates :subject, presence: true, length: { maximum: 30 }
  validates :title, presence: true, length: { maximum: 200 }
  validates :estimated_minutes, numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 180 }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :source, inclusion: { in: SOURCES }

  scope :ordered, -> { order(position: :asc, id: :asc) }

  private

  def normalize_fields
    self.subject = subject.to_s.strip
    self.title = title.to_s.strip
  end
end
