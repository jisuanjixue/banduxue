# Strictly append-only immutable L1 teacher correction fact for an AI Tutoring Profile observation.
# Flows back into the L1 raw fact layer so subsequent L3 AI synthesis incorporates teacher feedback.
class StudentProfileFeedback < ApplicationRecord
  TYPE_INACCURATE = "inaccurate"
  TYPE_OUTDATED = "outdated"
  TYPE_SUPPLEMENT = "supplement"
  TYPE_RESOLVED = "resolved"
  FEEDBACK_TYPES = [ TYPE_INACCURATE, TYPE_OUTDATED, TYPE_SUPPLEMENT, TYPE_RESOLVED ].freeze

  FEEDBACK_TYPE_LABELS = {
    TYPE_INACCURATE => "判断有偏差",
    TYPE_OUTDATED => "情况已变化",
    TYPE_SUPPLEMENT => "补充线下观察",
    TYPE_RESOLVED => "该问题已改善"
  }.freeze

  MAX_CORRECTION_NOTE_LENGTH = 500

  belongs_to :campus
  belongs_to :student
  belongs_to :student_tutoring_profile
  belongs_to :submitted_by_user, class_name: "User"

  before_validation :normalize_fields
  before_update :raise_immutable_record!, prepend: true
  before_destroy :raise_immutable_record!, prepend: true

  validates :insight_key, presence: true, length: { maximum: 80 }
  validates :insight_snapshot, length: { maximum: 300 }
  validates :feedback_type, inclusion: { in: FEEDBACK_TYPES }
  validates :correction_note, presence: true, length: { maximum: MAX_CORRECTION_NOTE_LENGTH }
  validates :ai_version_at_feedback, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :recorded_at, presence: true

  scope :recent_first, -> { order(recorded_at: :desc, id: :desc) }
  scope :recent_within, ->(days, as_of: Time.current) { where("recorded_at >= ?", as_of - days.days) }

  def feedback_type_label
    FEEDBACK_TYPE_LABELS.fetch(feedback_type.to_s, feedback_type.to_s)
  end

  def readonly?
    persisted?
  end

  def delete
    raise_immutable_record!
  end

  def self.update_all(*)
    raise ActiveRecord::ReadOnlyRecord, "L1 教师纠偏事实记录只增不改，禁止批量修改"
  end

  def self.delete_all(*)
    raise ActiveRecord::ReadOnlyRecord, "L1 教师纠偏事实记录只增不改，禁止批量删除"
  end

  private

  def normalize_fields
    self.insight_key = insight_key.to_s.strip
    self.insight_snapshot = insight_snapshot.to_s.strip.slice(0, 300)
    self.feedback_type = feedback_type.to_s.strip.presence || TYPE_INACCURATE
    self.correction_note = correction_note.to_s.strip
  end

  def raise_immutable_record!
    raise ActiveRecord::ReadOnlyRecord, "L1 教师纠偏事实记录只增不改，禁止原地修改或物理删除"
  end
end
