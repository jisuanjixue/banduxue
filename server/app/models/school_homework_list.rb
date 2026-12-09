# Shared daily School Homework List uniquely scoped to (SchoolClass, homework_date).
# Every in_care Student belonging to this SchoolClass in the same Campus automatically
# mounts these HomeworkItems on that date without per-student duplication.
class SchoolHomeworkList < ApplicationRecord
  belongs_to :campus
  belongs_to :school_class
  belongs_to :source_media_asset, class_name: "MediaAsset", optional: true
  belongs_to :created_by_user, class_name: "User"
  belongs_to :updated_by_user, class_name: "User"
  has_many :homework_items, -> { order(position: :asc, id: :asc) }, dependent: :destroy

  validates :homework_date, presence: true
  validates :school_class_id, uniqueness: {
    scope: :homework_date,
    message: "该日校班级当日已存在学校作业清单"
  }
  validate :school_class_belongs_to_campus
  validate :source_media_belongs_to_campus

  def self.for_student_on(student:, date: Date.current)
    return nil unless student&.in_care_on?(today: date)

    includes(:homework_items, :updated_by_user)
      .find_by(campus_id: student.campus_id, school_class_id: student.school_class_id, homework_date: date)
  end

  private

  def school_class_belongs_to_campus
    return if school_class.nil? || campus_id.blank?
    return if school_class.campus_id == campus_id

    errors.add(:school_class_id, "所选日校班级不属于当前校区")
  end

  def source_media_belongs_to_campus
    return if source_media_asset.nil? || campus_id.blank?
    return if source_media_asset.campus_id.blank? || source_media_asset.campus_id == campus_id

    errors.add(:source_media_asset_id, "作业通知照片不属于当前校区")
  end
end
