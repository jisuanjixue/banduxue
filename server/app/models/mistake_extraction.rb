# Tracks a single mistake-containing photo's asynchronous AI vision extraction job
# (queued -> processing -> succeeded / failed / empty) so Tutors can monitor progress,
# retry after timeout/error, or fall back to manual MistakeRecord entry against the same photo.
class MistakeExtraction < ApplicationRecord
  STATUS_QUEUED = "queued"
  STATUS_PROCESSING = "processing"
  STATUS_SUCCEEDED = "succeeded"
  STATUS_FAILED = "failed"
  STATUS_EMPTY = "empty"
  STATUS_RESOLVED_MANUAL = "resolved_manual"
  STATUSES = [
    STATUS_QUEUED,
    STATUS_PROCESSING,
    STATUS_SUCCEEDED,
    STATUS_FAILED,
    STATUS_EMPTY,
    STATUS_RESOLVED_MANUAL
  ].freeze

  STATUS_LABELS = {
    STATUS_QUEUED => "等待 AI 识题",
    STATUS_PROCESSING => "AI 正在切分错题",
    STATUS_SUCCEEDED => "已完成错题入库",
    STATUS_FAILED => "识题超时或失败",
    STATUS_EMPTY => "未识别出有效错题",
    STATUS_RESOLVED_MANUAL => "已手动补录错题"
  }.freeze

  belongs_to :campus
  belongs_to :student
  belongs_to :media_asset
  belongs_to :daily_report, optional: true
  belongs_to :daily_report_photo, optional: true
  belongs_to :requested_by_user, class_name: "User"
  has_many :mistake_records, dependent: :nullify

  validates :recorded_date, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :extracted_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :recent_first, -> { order(created_at: :desc, id: :desc) }
  scope :attention_needed_or_active, -> { where(status: [ STATUS_QUEUED, STATUS_PROCESSING, STATUS_FAILED, STATUS_EMPTY ]) }

  def status_label
    STATUS_LABELS.fetch(status.to_s, status.to_s)
  end

  def can_retry?
    status == STATUS_FAILED || status == STATUS_EMPTY
  end
end
