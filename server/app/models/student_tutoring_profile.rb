# L3 Student Tutoring Profile enforcing physical dual-zone write-channel isolation:
# - Manual Zone (`manual_notes`, `manual_lock_version`, `manual_updated_by_user_id`, `manual_updated_at`):
#   mutable ONLY via `write_manual_zone!` (`:manual` channel) with optimistic locking.
# - AI Zone (`ai_summary`, `ai_evidence_refs`, `ai_version`, `ai_refreshed_at`):
#   mutable ONLY via `write_ai_zone!` (`:ai` channel).
# Any cross-zone or unguarded mutation raises `WriteChannelViolationError` at the model layer.
class StudentTutoringProfile < ApplicationRecord
  class WriteChannelViolationError < StandardError; end

  MANUAL_ZONE_COLUMNS = %w[
    manual_notes
    manual_lock_version
    manual_updated_by_user_id
    manual_updated_at
  ].freeze

  AI_ZONE_COLUMNS = %w[
    ai_summary
    ai_evidence_refs
    ai_version
    ai_refreshed_at
  ].freeze

  PROTECTED_ZONE_COLUMNS = (MANUAL_ZONE_COLUMNS + AI_ZONE_COLUMNS).freeze
  MAX_MANUAL_NOTES_LENGTH = 1000
  # Canonical Three-Tier Learning Memory synthesis & weak-point lookback windows.
  L2_WINDOW_DAYS = 28
  L1_WINDOW_DAYS = 14

  belongs_to :campus
  belongs_to :student
  belongs_to :manual_updated_by_user, class_name: "User", optional: true
  has_many :revisions, class_name: "StudentTutoringProfileRevision", dependent: :restrict_with_exception
  has_many :feedbacks, class_name: "StudentProfileFeedback", dependent: :restrict_with_exception

  before_validation :enforce_write_channel_guard!
  before_save :enforce_write_channel_guard!, prepend: true

  validates :student_id, uniqueness: true
  validates :manual_notes, length: { maximum: MAX_MANUAL_NOTES_LENGTH }
  validates :manual_lock_version, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :ai_version, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  # Explicitly scopes writes to one physical zone channel (`:manual`, `:ai`, or `:system`).
  def with_write_channel(channel)
    previous = @active_write_channel
    @active_write_channel = channel.to_sym
    yield self
  ensure
    @active_write_channel = previous
  end

  # Sole model-layer writer for the Manual Zone ("老师人工固定备注区").
  # Never touches any AI zone column and enforces optimistic locking via `expected_lock_version`.
  def write_manual_zone!(manual_notes:, expected_lock_version:, actor:, now: Time.current)
    if dirty_ai_zone_columns.any?
      raise WriteChannelViolationError, "人工写入通道检测到 AI 自动综合区脏字段，已拒绝跨区写入"
    end

    if manual_lock_version != expected_lock_version.to_i
      raise DomainError.new(
        code: "stale_manual_notes_version",
        message: "老师人工固定备注已被其他同事更新，请刷新最新版本后再保存",
        http_status: :conflict,
        details: { current_lock_version: manual_lock_version }
      )
    end

    with_write_channel(:manual) do
      update!(
        manual_notes: manual_notes.to_s.strip,
        manual_lock_version: manual_lock_version + 1,
        manual_updated_by_user_id: actor.id,
        manual_updated_at: now
      )
    end
  end

  # Sole model-layer writer for the AI Zone ("AI 自动综合区").
  # Physically incapable of modifying any Manual Zone column even if callers pass unexpected keys.
  def write_ai_zone!(ai_summary:, ai_evidence_refs:, refreshed_at: Time.current)
    if dirty_manual_zone_columns.any?
      raise WriteChannelViolationError, "AI 写入通道严禁修改「老师人工固定备注区」字段"
    end

    sanitized_summary = sanitize_ai_summary_hash(ai_summary)
    sanitized_refs = Array(ai_evidence_refs).select { |ref| ref.is_a?(Hash) }

    with_write_channel(:ai) do
      update!(
        ai_summary: sanitized_summary,
        ai_evidence_refs: sanitized_refs,
        ai_version: ai_version.to_i + 1,
        ai_refreshed_at: refreshed_at
      )
    end
  end

  # System-channel metadata updates (lifecycle freeze/unfreeze and cross-campus transfer).
  def freeze_profile!(at: Time.current)
    return self if frozen_at.present?

    with_write_channel(:system) do
      update!(frozen_at: at)
    end
  end

  def unfreeze_profile!
    return self if frozen_at.nil?

    with_write_channel(:system) do
      update!(frozen_at: nil)
    end
  end

  # Atomically finds or creates an empty L3 StudentTutoringProfile shell for a student.
  # Shared by LearningMemoryService and ProfileSynthesizer to prevent circular service coupling.
  def self.find_or_create_for!(student:)
    existing = find_by(student_id: student.id)
    return existing if existing.present?

    ActiveRecord::Base.transaction(requires_new: true) do
      create!(
        campus_id: student.campus_id,
        student_id: student.id
      )
    end
  rescue ActiveRecord::RecordNotUnique
    find_by!(student_id: student.id)
  end

  # Authoritative batch sweep freezing L3 profiles of expired and archived students.
  def self.freeze_inactive_students!(today: Date.current, at: Time.current)
    inactive_ids = (Student.effectively_expired(today: today).pluck(:id) + Student.archived.pluck(:id)).uniq
    if inactive_ids.any?
      where(student_id: inactive_ids, frozen_at: nil).find_each do |profile|
        profile.freeze_profile!(at: at)
      end
    end
    inactive_ids
  end

  # Authoritative single-student freeze/unfreeze synchronization against current in-care status.
  def sync_freeze_state!(student: self.student, today: Date.current, at: Time.current)
    if student&.in_care_on?(today: today)
      unfreeze_profile!
    else
      freeze_profile!(at: at)
    end
  end

  def reassign_campus!(new_campus_id)
    return self if campus_id == new_campus_id.to_i

    with_write_channel(:system) do
      update!(campus_id: new_campus_id.to_i)
    end
  end

  # Block low-level `update_columns` from bypassing physical write-channel isolation.
  def update_columns(attributes)
    keys = attributes.keys.map(&:to_s)
    assert_channel_allows_columns!(
      manual_cols: keys & MANUAL_ZONE_COLUMNS,
      ai_cols: keys & AI_ZONE_COLUMNS
    )
    super
  end

  # Block table-wide and relation-scoped `update_all` from mutating protected zone columns directly.
  def self.assert_update_all_allowed!(updates)
    touches_protected =
      if updates.is_a?(Hash)
        (updates.keys.map(&:to_s) & PROTECTED_ZONE_COLUMNS).any?
      else
        sql = updates.to_s
        PROTECTED_ZONE_COLUMNS.any? { |col| sql.include?(col) }
      end

    return unless touches_protected

    raise WriteChannelViolationError, "学员辅学画像受双区物理隔离保护，禁止使用 update_all 绕过写入通道"
  end

  def self.update_all(updates)
    assert_update_all_allowed!(updates)
    super
  end

  module RelationWriteChannelGuard
    def update_all(updates)
      StudentTutoringProfile.assert_update_all_allowed!(updates)
      super
    end
  end
  relation_delegate_class(ActiveRecord::Relation).prepend(RelationWriteChannelGuard)

  private

  def enforce_write_channel_guard!
    assert_channel_allows_columns!(
      manual_cols: dirty_manual_zone_columns,
      ai_cols: dirty_ai_zone_columns
    )
  end

  def assert_channel_allows_columns!(manual_cols:, ai_cols:)
    return if manual_cols.empty? && ai_cols.empty?

    if manual_cols.any? && ai_cols.any?
      raise WriteChannelViolationError, "禁止在同一次写入中同时修改人工固定备注区与 AI 自动综合区"
    end

    case @active_write_channel
    when :manual
      if ai_cols.any?
        raise WriteChannelViolationError, "人工写入通道严禁修改「AI 自动综合区」字段：#{ai_cols.join(', ')}"
      end
    when :ai
      if manual_cols.any?
        raise WriteChannelViolationError, "AI 写入通道严禁修改「老师人工固定备注区」字段：#{manual_cols.join(', ')}"
      end
    when :system
      raise WriteChannelViolationError, "系统元数据通道严禁修改画像双区正文内容"
    else
      raise WriteChannelViolationError, "学员辅学画像双区字段必须经由专用写入通道（write_manual_zone! / write_ai_zone!）修改"
    end
  end

  def dirty_manual_zone_columns
    MANUAL_ZONE_COLUMNS.select { |col| zone_column_mutating?(col) }
  end

  def dirty_ai_zone_columns
    AI_ZONE_COLUMNS.select { |col| zone_column_mutating?(col) }
  end

  def zone_column_mutating?(col)
    if new_record?
      !blank_zone_default?(col, read_attribute(col))
    else
      will_save_change_to_attribute?(col)
    end
  end

  def blank_zone_default?(col, value)
    case col
    when "manual_notes" then value.to_s.empty?
    when "manual_lock_version", "ai_version" then value.to_i.zero?
    when "manual_updated_by_user_id", "manual_updated_at", "ai_refreshed_at" then value.nil?
    when "ai_summary" then value.blank?
    when "ai_evidence_refs" then Array(value).empty?
    else true
    end
  end

  def sanitize_ai_summary_hash(raw)
    return {} unless raw.is_a?(Hash)

    raw.deep_stringify_keys.reject { |k, _| k.start_with?("manual_") }
  end
end
