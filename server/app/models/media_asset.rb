class MediaAsset < ApplicationRecord
  CATEGORIES = %w[homework mistake handwriting_sample practice_sheet general].freeze
  DEFAULT_SIGNED_URL_TTL = 15.minutes

  belongs_to :uploaded_by, class_name: "User"
  belongs_to :owner_user, class_name: "User"

  has_one_attached :file

  validates :category, inclusion: { in: CATEGORIES }
  validates :moderation_status, inclusion: { in: %w[approved] }

  # Enforces minor media privacy: guest accounts and unrelated parents can never
  # obtain signed URLs for another family's uploaded media.
  def accessible_by?(user:, active_role:)
    return false if user.nil? || active_role.blank?

    case active_role.to_s
    when User::MANAGER, User::TUTOR
      true
    when User::PARENT
      owner_user_id == user.id || uploaded_by_id == user.id
    else
      false
    end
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
end
