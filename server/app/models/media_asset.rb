class MediaAsset < ApplicationRecord
  CATEGORIES = %w[homework homework_notice voice_comment mistake handwriting_sample practice_sheet general].freeze
  DEFAULT_SIGNED_URL_TTL = 15.minutes

  belongs_to :uploaded_by, class_name: "User"
  belongs_to :owner_user, class_name: "User"
  belongs_to :student, optional: true
  belongs_to :campus, optional: true

  has_one_attached :file

  before_validation :sync_campus_from_student

  validates :category, inclusion: { in: CATEGORIES }
  validates :moderation_status, inclusion: { in: %w[approved] }

  # Delegates minor media privacy verification to the single authoritative Access::Scope module.
  def accessible_by?(user:, active_role:)
    Access::Scope.new(user: user, active_role: active_role).media_accessible?(self)
  end

  def issue_signed_url(expires_in: DEFAULT_SIGNED_URL_TTL)
    raise "Storage must not be public" if ActiveStorage::Blob.service.public?
    raise ActiveRecord::RecordNotFound, "媒体文件不存在" unless file.attached?

    {
      signed_url: file.blob.url(expires_in: expires_in, disposition: :inline),
      expires_in_seconds: expires_in.to_i,
      expires_at: expires_in.from_now.iso8601
    }
  end

  private

  def sync_campus_from_student
    self.campus_id = student.campus_id if student.present?
  end
end
