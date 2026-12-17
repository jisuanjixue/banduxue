# Spoiler-Free Socratic Guide Card (防剧透启发式讲题卡) pre-generated asynchronously
# on-demand for high-value mistakes (Top 3 weak knowledge points, PracticeSheet selections,
# or explicit staff manual trigger).
#
# Lifecycle:
#   queued -> generating -> draft | ai_fallback -> published (via human confirm gate)
#
# Hard invariants:
# - Parents NEVER see any status other than `published`.
# - `answer_default_folded` is ALWAYS `true` so reference answers stay collapsed by default.
# - Same-brand cache reuse ONLY matches unedited, non-fallback, non-personalized
#   (`cache_eligible: true`, `manually_edited: false`, `fallback_reason: nil`) draft/published cards.
class MistakeGuideCard < ApplicationRecord
  DEFAULT_PROMPT_VERSION = "v1"

  STATUS_QUEUED = "queued"
  STATUS_GENERATING = "generating"
  STATUS_DRAFT = "draft"
  STATUS_AI_FALLBACK = "ai_fallback"
  STATUS_PUBLISHED = "published"
  STATUSES = [
    STATUS_QUEUED,
    STATUS_GENERATING,
    STATUS_DRAFT,
    STATUS_AI_FALLBACK,
    STATUS_PUBLISHED
  ].freeze
  IN_FLIGHT_STATUSES = [ STATUS_QUEUED, STATUS_GENERATING ].freeze
  EDITABLE_STATUSES = [ STATUS_DRAFT, STATUS_AI_FALLBACK ].freeze
  RETRYABLE_STATUSES = [ STATUS_AI_FALLBACK ].freeze
  CACHEABLE_STATUSES = [ STATUS_DRAFT, STATUS_PUBLISHED ].freeze

  STATUS_LABELS = {
    STATUS_QUEUED => "排队生成中",
    STATUS_GENERATING => "AI 生成中",
    STATUS_DRAFT => "已就绪",
    STATUS_AI_FALLBACK => "降级模板",
    STATUS_PUBLISHED => "已放行"
  }.freeze

  TRIGGER_TOP_WEAK = "top_weak_knowledge"
  TRIGGER_PRACTICE_SHEET = "practice_sheet"
  TRIGGER_MANUAL = "manual"
  TRIGGER_SOURCES = [
    TRIGGER_TOP_WEAK,
    TRIGGER_PRACTICE_SHEET,
    TRIGGER_MANUAL
  ].freeze

  TRIGGER_SOURCE_LABELS = {
    TRIGGER_TOP_WEAK => "本周 Top 3 薄弱点自动生成",
    TRIGGER_PRACTICE_SHEET => "巩固练习卷自动生成",
    TRIGGER_MANUAL => "老师手动触发"
  }.freeze

  PUBLISHED_VIA_DAILY_REPORT = "daily_report"
  PUBLISHED_VIA_PRACTICE_SHEET = "practice_sheet"
  PUBLISHED_VIAS = [
    PUBLISHED_VIA_DAILY_REPORT,
    PUBLISHED_VIA_PRACTICE_SHEET
  ].freeze

  FALLBACK_REASON_AI_TIMEOUT = "ai_timeout"
  FALLBACK_REASON_INVALID_RESPONSE = "invalid_response"
  FALLBACK_REASON_CONTENT_SAFETY = "content_safety"
  FALLBACK_REASON_AI_ERROR = "ai_error"
  FALLBACK_REASON_STUDENT_NOT_IN_CARE = "student_not_in_care"
  FALLBACK_REASONS = [
    FALLBACK_REASON_AI_TIMEOUT,
    FALLBACK_REASON_INVALID_RESPONSE,
    FALLBACK_REASON_CONTENT_SAFETY,
    FALLBACK_REASON_AI_ERROR,
    FALLBACK_REASON_STUDENT_NOT_IN_CARE
  ].freeze

  FALLBACK_REASON_LABELS = {
    FALLBACK_REASON_AI_TIMEOUT => "AI 生成超过 15 秒超时，已自动切换标准 3 步引导模板",
    FALLBACK_REASON_INVALID_RESPONSE => "AI 返回结构不完整，已自动切换标准 3 步引导模板",
    FALLBACK_REASON_CONTENT_SAFETY => "AI 草稿未通过内容安全审核，已自动切换标准 3 步引导模板",
    FALLBACK_REASON_AI_ERROR => "AI 服务暂时繁忙，已自动切换标准 3 步引导模板",
    FALLBACK_REASON_STUDENT_NOT_IN_CARE => "学员当前未处于在托状态，已停止调用 AI 并保留标准引导模板"
  }.freeze

  MAX_STEP_LENGTH = 500
  MAX_ANSWER_LENGTH = 600

  belongs_to :campus
  belongs_to :student
  belongs_to :mistake_record
  belongs_to :created_by_user, class_name: "User", optional: true
  belongs_to :updated_by_user, class_name: "User", optional: true
  belongs_to :approved_by_user, class_name: "User", optional: true

  before_validation :enforce_default_folded_flag

  validates :mistake_record_id, uniqueness: true
  validates :status, inclusion: { in: STATUSES }
  validates :prompt_version, presence: true, length: { maximum: 24 }
  validates :content_hash, length: { maximum: 64 }, allow_blank: true
  validates :trigger_source, inclusion: { in: TRIGGER_SOURCES }
  validates :fallback_reason, inclusion: { in: FALLBACK_REASONS }, allow_nil: true
  validates :published_via, inclusion: { in: PUBLISHED_VIAS }, allow_nil: true
  validates :answer_default_folded, inclusion: { in: [ true ] }
  validates :step1_focus, :step2_hint, :step3_mini_check, length: { maximum: MAX_STEP_LENGTH }
  validates :folded_answer, length: { maximum: MAX_ANSWER_LENGTH }
  validates :generation_duration_ms,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 },
    allow_nil: true

  scope :published, -> { where(status: STATUS_PUBLISHED) }
  scope :cache_candidates, ->(content_hash:, prompt_version: DEFAULT_PROMPT_VERSION) {
    where(
      content_hash: content_hash,
      prompt_version: prompt_version,
      cache_eligible: true,
      manually_edited: false,
      fallback_reason: nil,
      status: CACHEABLE_STATUSES
    )
      .where.not(step1_focus: "")
      .where.not(step2_hint: "")
      .where.not(step3_mini_check: "")
      .where.not(folded_answer: "")
      .order(
        Arel.sql("CASE WHEN status = '#{STATUS_PUBLISHED}' THEN 0 ELSE 1 END"),
        updated_at: :desc,
        id: :desc
      )
  }

  def queued?
    status == STATUS_QUEUED
  end

  def generating?
    status == STATUS_GENERATING
  end

  def draft?
    status == STATUS_DRAFT
  end

  def ai_fallback?
    status == STATUS_AI_FALLBACK
  end

  def published?
    status == STATUS_PUBLISHED
  end

  def in_flight?
    IN_FLIGHT_STATUSES.include?(status)
  end

  def editable?
    EDITABLE_STATUSES.include?(status)
  end

  def can_retry?
    RETRYABLE_STATUSES.include?(status)
  end

  def status_label
    STATUS_LABELS.fetch(status.to_s, status.to_s)
  end

  def trigger_source_label
    TRIGGER_SOURCE_LABELS.fetch(trigger_source.to_s, trigger_source.to_s)
  end

  def fallback_reason_label
    return nil if fallback_reason.blank?

    FALLBACK_REASON_LABELS.fetch(fallback_reason.to_s, "已切换标准 3 步引导模板")
  end

  private

  def enforce_default_folded_flag
    self.answer_default_folded = true
  end
end
