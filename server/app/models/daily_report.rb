# Student Daily Report lifecycle model (collecting -> ai_generating -> ready_for_review / ai_fallback -> sent).
# Hard product invariant: only `sent` reports are ever visible to bound parents or trigger notifications.
class DailyReport < ApplicationRecord
  STATUS_COLLECTING = "collecting"
  STATUS_AI_GENERATING = "ai_generating"
  STATUS_READY_FOR_REVIEW = "ready_for_review"
  STATUS_AI_FALLBACK = "ai_fallback"
  STATUS_SENT = "sent"
  STATUSES = [
    STATUS_COLLECTING,
    STATUS_AI_GENERATING,
    STATUS_READY_FOR_REVIEW,
    STATUS_AI_FALLBACK,
    STATUS_SENT
  ].freeze

  GRADE_BAND_LOWER = "lower_primary"
  GRADE_BAND_UPPER = "upper_primary"
  GRADE_BANDS = [ GRADE_BAND_LOWER, GRADE_BAND_UPPER ].freeze

  MAX_PHOTOS = 3
  PARENT_REACTIONS = [
    "老师辛苦了",
    "已阅，回家配合巩固"
  ].freeze
  MAX_NEXT_DAY_NOTE_LENGTH = 200

  STATUS_LABELS = {
    STATUS_COLLECTING => "草稿采集中",
    STATUS_AI_GENERATING => "AI 生成中",
    STATUS_READY_FOR_REVIEW => "待人工确认",
    STATUS_AI_FALLBACK => "AI 超时·手动降级待发",
    STATUS_SENT => "已发送家长"
  }.freeze

  belongs_to :campus
  belongs_to :student
  belongs_to :care_group
  belongs_to :voice_media_asset, class_name: "MediaAsset", optional: true
  belongs_to :operator_user, class_name: "User"
  belongs_to :sent_by_user, class_name: "User", optional: true
  belongs_to :first_read_by_user, class_name: "User", optional: true
  belongs_to :parent_reacted_by_user, class_name: "User", optional: true
  belongs_to :next_day_note_by_user, class_name: "User", optional: true
  belongs_to :next_day_note_acknowledged_by_user, class_name: "User", optional: true
  has_many :daily_report_photos, -> { order(position: :asc, id: :asc) }, dependent: :destroy
  has_many :mistake_extractions, dependent: :nullify
  has_many :mistake_records, dependent: :nullify
  has_one :habit_point_ledger, -> { where(entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD) }, dependent: :nullify

  validates :report_date, presence: true
  validates :grade_band, inclusion: { in: GRADE_BANDS }
  validates :status, inclusion: { in: STATUSES }
  validates :student_id, uniqueness: {
    scope: :report_date,
    message: "该学员当日已存在每日学情日报记录"
  }
  validates :tutor_notes, length: { maximum: 500 }, allow_nil: true
  validates :ai_highlight, length: { maximum: 1000 }, allow_nil: true
  validates :ai_detail, length: { maximum: 1500 }, allow_nil: true
  validates :ai_advice, length: { maximum: 1000 }, allow_nil: true
  validates :parent_reaction, inclusion: { in: PARENT_REACTIONS }, allow_nil: true
  validates :next_day_note, length: { maximum: MAX_NEXT_DAY_NOTE_LENGTH }, allow_nil: true

  scope :sent, -> { where(status: STATUS_SENT) }
  scope :recent_first, -> { order(report_date: :desc, id: :desc) }
  scope :with_publishing_associations, -> {
    includes(
      :operator_user, :sent_by_user, :voice_media_asset, :habit_point_ledger,
      :next_day_note_acknowledged_by_user,
      daily_report_photos: [ :media_asset, :mistake_extraction ],
      mistake_records: [
        :source_media_asset, :status_updated_by_user, :created_by_user, :updated_by_user,
        { mistake_guide_card: [ :updated_by_user, :approved_by_user ] }
      ]
    )
  }
  scope :with_engagement_associations, -> {
    includes(
      :sent_by_user, :campus, :habit_point_ledger,
      :next_day_note_acknowledged_by_user,
      daily_report_photos: :media_asset,
      mistake_records: :mistake_guide_card
    )
  }

  def self.grade_band_for(grade)
    grade.to_i <= 2 ? GRADE_BAND_LOWER : GRADE_BAND_UPPER
  end

  def self.grade_band_label(band)
    band.to_s == GRADE_BAND_LOWER ? "1–2年级（习惯与书写专版）" : "3–6年级（分科错因与效率专版）"
  end

  def self.status_label_for(status)
    return "待采集日报" if status.blank?

    STATUS_LABELS.fetch(status.to_s, status.to_s)
  end

  def sent?
    status == STATUS_SENT
  end

  def ai_fallback?
    status == STATUS_AI_FALLBACK
  end

  def parent_read?
    first_read_at.present?
  end

  def next_day_note_acknowledged?
    next_day_note_acknowledged_at.present?
  end

  def status_label
    self.class.status_label_for(status)
  end

  def grade_band_label
    self.class.grade_band_label(grade_band)
  end
end
