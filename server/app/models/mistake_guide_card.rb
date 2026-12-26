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
  TEXT_FIELDS = %i[step1_focus step2_hint step3_mini_check folded_answer].freeze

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
  # Single authoritative DailyReport <-> MistakeGuideCard linkage predicate shared by
  # staff previews, zero-SQL parent report counts, and bundled DailyReport release.
  scope :for_daily_report, ->(student_id:, report_id:, report_date:) {
    base = joins(:mistake_record).where(student_id: student_id)
    if report_id.present?
      base.where("mistake_records.daily_report_id = ? OR mistake_records.recorded_date = ?", report_id, report_date)
    else
      base.where(mistake_records: { recorded_date: report_date })
    end
  }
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

  # Single authoritative 4-field content validation shared by standalone staff edits
  # and pre-transaction bundled release checks.
  def self.validate_guide_texts!(step1_focus:, step2_hint:, step3_mini_check:, folded_answer:)
    if step1_focus.empty? || step2_hint.empty? || step3_mini_check.empty? || folded_answer.empty?
      raise DomainError.new(
        code: "invalid_guide_card_content",
        message: "三步启发引导（圈题眼、提示思路、同类小检验）与折叠参考答案均不能为空"
      )
    end

    if step1_focus.length > MAX_STEP_LENGTH ||
       step2_hint.length > MAX_STEP_LENGTH ||
       step3_mini_check.length > MAX_STEP_LENGTH
      raise DomainError.new(
        code: "guide_card_step_too_long",
        message: "每步启发引导文本最多 #{MAX_STEP_LENGTH} 字"
      )
    end

    if folded_answer.length > MAX_ANSWER_LENGTH
      raise DomainError.new(
        code: "guide_card_answer_too_long",
        message: "折叠参考答案最多 #{MAX_ANSWER_LENGTH} 字"
      )
    end
  end

  def assert_editable!
    if published?
      raise DomainError.new(
        code: "guide_card_already_published",
        message: "该启发式讲题卡已确认放行给家长，锁定快照不可再修改"
      )
    end

    if in_flight?
      raise DomainError.new(
        code: "guide_card_generating",
        message: "启发式讲题卡正在生成中，请稍候完成后再编辑"
      )
    end
  end

  # Merges sparse tutor-supplied edits onto existing persisted fields and trims whitespace.
  def merged_guide_texts(attrs = {})
    {
      step1_focus: (attrs.key?(:step1_focus) ? attrs[:step1_focus] : step1_focus).to_s.strip,
      step2_hint: (attrs.key?(:step2_hint) ? attrs[:step2_hint] : step2_hint).to_s.strip,
      step3_mini_check: (attrs.key?(:step3_mini_check) ? attrs[:step3_mini_check] : step3_mini_check).to_s.strip,
      folded_answer: (attrs.key?(:folded_answer) ? attrs[:folded_answer] : folded_answer).to_s.strip
    }
  end

  # Persists a standalone Tutor/Manager edit under row lock.
  # Tutor-edited cards never enter shared brand cache, and editing an `ai_fallback` card
  # promotes it to `draft` so automatic PracticeSheet triggers will not overwrite tutor text.
  def apply_manual_edit!(texts:, actor:)
    assert_editable!
    self.class.validate_guide_texts!(**texts)

    update_attrs = texts.merge(
      answer_default_folded: true,
      manually_edited: true,
      cache_eligible: false,
      updated_by_user: actor
    )
    if ai_fallback?
      update_attrs[:status] = STATUS_DRAFT
      update_attrs[:fallback_reason] = nil
    end

    update!(update_attrs)
  end

  # Persists a deterministic 3-step fallback snapshot on timeout, error, moderation failure,
  # or non-in-care guard. Never overwrites existing text when `preserve_existing: true`.
  def apply_fallback!(template:, reason:, duration_ms:, content_hash: nil, preserve_existing: false, now: Time.current)
    update_attrs = {
      status: STATUS_AI_FALLBACK,
      cache_hit: false,
      cache_eligible: false,
      fallback_reason: reason,
      step1_focus: preserve_existing ? (step1_focus.presence || template[:step1_focus]) : template[:step1_focus],
      step2_hint: preserve_existing ? (step2_hint.presence || template[:step2_hint]) : template[:step2_hint],
      step3_mini_check: preserve_existing ? (step3_mini_check.presence || template[:step3_mini_check]) : template[:step3_mini_check],
      folded_answer: preserve_existing ? (folded_answer.presence || template[:folded_answer]) : template[:folded_answer],
      answer_default_folded: true,
      generation_duration_ms: duration_ms,
      generated_at: now
    }
    update_attrs[:content_hash] = content_hash if content_hash.present?

    update!(update_attrs)
  end

  # Locks and transitions an unpublished card to `published` during DailyReport or PracticeSheet
  # human-gate confirmation. Returns true if newly published, false if already published.
  def publish_in_bundle!(actor:, published_via:, now:, edit_texts: nil, fallback_loader: nil)
    return false if published?

    texts = merged_guide_texts(edit_texts || {})
    fallback_needed = false

    # Fill deterministic 3-step fallback if a still-queued/generating card is confirmed early.
    if texts.values.any?(&:empty?)
      template = fallback_loader.call(mistake_record)
      TEXT_FIELDS.each do |field|
        texts[field] = template[field] if texts[field].empty?
      end
      fallback_needed = true
    end

    update_attrs = texts.merge(
      status: STATUS_PUBLISHED,
      answer_default_folded: true,
      approved_by_user: actor,
      approved_at: now,
      published_via: published_via
    )

    if edit_texts.present?
      update_attrs[:manually_edited] = true
      update_attrs[:cache_eligible] = false
      update_attrs[:fallback_reason] = nil
      update_attrs[:updated_by_user] = actor
    elsif fallback_needed
      update_attrs[:cache_eligible] = false
      update_attrs[:fallback_reason] = fallback_reason.presence || FALLBACK_REASON_AI_TIMEOUT
      update_attrs[:generated_at] = generated_at || now
    end

    update!(update_attrs)
    true
  end

  private

  def enforce_default_folded_flag
    self.answer_default_folded = true
  end
end
