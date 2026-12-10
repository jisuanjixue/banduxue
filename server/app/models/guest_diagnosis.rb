# Individual prospective-parent AI mistake diagnosis run uploaded from the Guest experience page.
class GuestDiagnosis < ApplicationRecord
  STATUS_QUEUED = "queued"
  STATUS_PROCESSING = "processing"
  STATUS_SUCCEEDED = "succeeded"
  STATUS_FAILED = "failed"
  STATUSES = [ STATUS_QUEUED, STATUS_PROCESSING, STATUS_SUCCEEDED, STATUS_FAILED ].freeze

  STATUS_LABELS = {
    STATUS_QUEUED => "排队识题中",
    STATUS_PROCESSING => "AI 正在诊断薄弱点",
    STATUS_SUCCEEDED => "诊断完成",
    STATUS_FAILED => "诊断失败"
  }.freeze

  belongs_to :guest_lead
  belongs_to :user
  belongs_to :media_asset
  belongs_to :referrer_parent_user, class_name: "User", optional: true
  belongs_to :referrer_student, class_name: "Student", optional: true
  belongs_to :referrer_campus, class_name: "Campus", optional: true

  validates :phone_number, presence: true, format: { with: /\A1\d{10}\z/ }
  validates :status, inclusion: { in: STATUSES }
  validates :child_grade, inclusion: { in: 1..6 }, allow_nil: true

  scope :recent_first, -> { order(created_at: :desc, id: :desc) }
  scope :with_associations, -> {
    includes(:guest_lead, :user, media_asset: { file_attachment: :blob })
  }

  def status_label
    STATUS_LABELS.fetch(status, status)
  end

  def succeeded?
    status == STATUS_SUCCEEDED
  end
end
