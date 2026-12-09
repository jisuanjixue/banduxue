class SchoolClass < ApplicationRecord
  GRADES = (1..6).freeze

  belongs_to :campus
  has_many :students, dependent: :restrict_with_error
  has_many :school_homework_lists, dependent: :destroy

  before_validation :normalize_fields

  validates :school_name, presence: true, length: { maximum: 60 }
  validates :grade, numericality: { only_integer: true, in: GRADES }
  validates :class_number, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 99 }
  validates :class_number, uniqueness: {
    scope: [ :campus_id, :school_name, :grade ],
    message: "同一学校、年级与班号的日校班级已存在，请勿重复创建"
  }

  scope :ordered, -> { order(school_name: :asc, grade: :asc, class_number: :asc) }

  def full_name
    "#{school_name}#{grade}年级#{class_number}班"
  end

  private

  def normalize_fields
    self.school_name = school_name.to_s.strip
  end
end
