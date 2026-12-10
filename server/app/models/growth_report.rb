# Weekly or Monthly Growth Report (成长报告) aggregating attendance, homework duration trends,
# mistake mastery, habit points/badges, and side-by-side handwriting progress samples.
# Hard invariant: NEVER visible to parents or pushed via WeChat until explicitly confirmed (`sent`).
class GrowthReport < ApplicationRecord
  PERIOD_WEEKLY = "weekly"
  PERIOD_MONTHLY = "monthly"
  PERIOD_TYPES = [ PERIOD_WEEKLY, PERIOD_MONTHLY ].freeze

  PERIOD_LABELS = {
    PERIOD_WEEKLY => "周度成长报告",
    PERIOD_MONTHLY => "月度成长报告"
  }.freeze

  STATUS_AI_GENERATING = "ai_generating"
  STATUS_READY_FOR_REVIEW = "ready_for_review"
  STATUS_AI_FALLBACK = "ai_fallback"
  STATUS_SENT = "sent"
  STATUSES = [
    STATUS_AI_GENERATING,
    STATUS_READY_FOR_REVIEW,
    STATUS_AI_FALLBACK,
    STATUS_SENT
  ].freeze

  STATUS_LABELS = {
    STATUS_AI_GENERATING => "AI 正在汇总评语",
    STATUS_READY_FOR_REVIEW => "待人工确认发送",
    STATUS_AI_FALLBACK => "AI 超时·可套用模板",
    STATUS_SENT => "已发送家长"
  }.freeze

  belongs_to :campus
  belongs_to :student
  belongs_to :early_handwriting_photo, class_name: "DailyReportPhoto", optional: true
  belongs_to :early_handwriting_media_asset, class_name: "MediaAsset", optional: true
  belongs_to :latest_handwriting_photo, class_name: "DailyReportPhoto", optional: true
  belongs_to :latest_handwriting_media_asset, class_name: "MediaAsset", optional: true
  belongs_to :operator_user, class_name: "User", optional: true
  belongs_to :sent_by_user, class_name: "User", optional: true

  validates :period_type, inclusion: { in: PERIOD_TYPES }
  validates :period_start_on, presence: true
  validates :period_end_on, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :title, presence: true, length: { maximum: 120 }
  validates :ai_summary, length: { maximum: 1500 }, allow_nil: true
  validates :ai_advice, length: { maximum: 1000 }, allow_nil: true
  validate :validate_period_order
  validate :validate_distinct_handwriting_samples

  scope :sent, -> { where(status: STATUS_SENT) }
  scope :recent_first, -> { order(period_end_on: :desc, id: :desc) }
  scope :with_associations, -> {
    includes(
      :campus, :operator_user, :sent_by_user,
      early_handwriting_media_asset: { file_attachment: :blob },
      latest_handwriting_media_asset: { file_attachment: :blob }
    )
  }

  def self.period_label_for(period_type)
    PERIOD_LABELS.fetch(period_type.to_s, period_type.to_s)
  end

  def self.status_label_for(status)
    STATUS_LABELS.fetch(status.to_s, status.to_s)
  end

  def sent?
    status == STATUS_SENT
  end

  def ai_fallback?
    status == STATUS_AI_FALLBACK
  end

  def period_label
    self.class.period_label_for(period_type)
  end

  def status_label
    self.class.status_label_for(status)
  end

  private

  def validate_period_order
    return if period_start_on.blank? || period_end_on.blank?

    if period_end_on < period_start_on
      errors.add(:period_end_on, "统计结束日期不能早于开始日期")
    end
  end

  def validate_distinct_handwriting_samples
    return if early_handwriting_photo_id.blank? || latest_handwriting_photo_id.blank?

    if early_handwriting_photo_id == latest_handwriting_photo_id
      errors.add(:latest_handwriting_photo_id, "前后对比不能选择同一张书写样本")
    end
  end
end
