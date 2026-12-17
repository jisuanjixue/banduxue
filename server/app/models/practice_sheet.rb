# AI-generated targeted Practice Sheet (巩固练习卷) containing 5..10 variant questions
# derived from 1..10 of a student's weak MistakeRecords, rendered into a private A4 PDF
# with a separate answer-key final page and supporting atomic batch mastery.
class PracticeSheet < ApplicationRecord
  MIN_MISTAKES = 1
  MAX_MISTAKES = 10
  DEFAULT_QUESTION_COUNT = 6
  MIN_QUESTION_COUNT = 5
  MAX_QUESTION_COUNT = 10
  SELECTABLE_MISTAKE_STATUSES = [
    MistakeRecord::STATUS_PENDING,
    MistakeRecord::STATUS_CORRECTED
  ].freeze

  STATUS_QUEUED = "queued"
  STATUS_GENERATING = "generating"
  STATUS_READY = "ready"
  STATUS_FAILED = "failed"
  STATUSES = [ STATUS_QUEUED, STATUS_GENERATING, STATUS_READY, STATUS_FAILED ].freeze

  STATUS_LABELS = {
    STATUS_QUEUED => "排队生成中",
    STATUS_GENERATING => "AI 出题与排版中",
    STATUS_READY => "A4 巩固练习卷已就绪",
    STATUS_FAILED => "生成失败，可重试"
  }.freeze

  belongs_to :campus
  belongs_to :student
  belongs_to :created_by_user, class_name: "User"
  belongs_to :pdf_media_asset, class_name: "MediaAsset", optional: true
  belongs_to :mastered_by_user, class_name: "User", optional: true
  belongs_to :published_by_user, class_name: "User", optional: true
  has_many :mistake_review_batches, dependent: :restrict_with_exception
  has_many :mistake_review_events, dependent: :restrict_with_exception

  validates :title, presence: true, length: { maximum: 120 }
  validates :practice_date, presence: true
  validates :question_count, numericality: {
    only_integer: true,
    in: MIN_QUESTION_COUNT..MAX_QUESTION_COUNT,
    message: "出题数量须在 #{MIN_QUESTION_COUNT} 至 #{MAX_QUESTION_COUNT} 道之间"
  }
  validates :status, inclusion: { in: STATUSES }
  validate :validate_source_mistake_ids

  scope :recent_first, -> { order(created_at: :desc, id: :desc) }
  scope :with_associations, -> {
    includes(:created_by_user, :mastered_by_user, :published_by_user, :pdf_media_asset)
  }

  def self.normalize_mistake_ids(raw_ids)
    Array(raw_ids).map(&:to_i).select(&:positive?).uniq
  end

  def status_label
    STATUS_LABELS.fetch(status.to_s, status.to_s)
  end

  def ready?
    status == STATUS_READY
  end

  def failed?
    status == STATUS_FAILED
  end

  def can_retry?
    failed?
  end

  def mastered?
    mastered_at.present?
  end

  def published?
    published_at.present?
  end

  private

  def validate_source_mistake_ids
    ids = self.class.normalize_mistake_ids(source_mistake_ids)
    if ids.size < MIN_MISTAKES || ids.size > MAX_MISTAKES
      errors.add(:source_mistake_ids, "请勾选 #{MIN_MISTAKES} 至 #{MAX_MISTAKES} 条错题记录生成巩固练习卷")
    end
  end
end
