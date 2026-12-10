class MediaAsset < ApplicationRecord
  CATEGORIES = %w[homework homework_notice voice_comment mistake handwriting_sample practice_sheet guest_diagnosis referral_qrcode general].freeze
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

  def self.storage_public?
    ActiveStorage::Blob.service.public?
  end

  def self.signed_envelope(asset, media_asset_id: nil)
    signed = asset&.signed_payload
    return signed if signed.present?

    {
      media_asset_id: media_asset_id || asset&.id,
      storage_public: storage_public?,
      signed_url: nil,
      expires_in_seconds: nil,
      expires_at: nil
    }
  end

  def issue_signed_url(expires_in: DEFAULT_SIGNED_URL_TTL)
    raise "Storage must not be public" if self.class.storage_public?
    raise ActiveRecord::RecordNotFound, "媒体文件不存在" unless file.attached?

    {
      signed_url: file.blob.url(expires_in: expires_in, disposition: :inline),
      expires_in_seconds: expires_in.to_i,
      expires_at: expires_in.from_now.iso8601
    }
  end

  # Canonical private signed-media payload shared across serializers and controllers,
  # keeping private-bucket verification and expiry metadata in one place.
  def signed_payload(include_file_meta: false, expires_in: DEFAULT_SIGNED_URL_TTL, default_content_type: nil)
    return nil unless file.attached?

    signed = issue_signed_url(expires_in: expires_in)
    payload = {
      media_asset_id: id,
      storage_public: self.class.storage_public?,
      signed_url: signed[:signed_url],
      expires_in_seconds: signed[:expires_in_seconds],
      expires_at: signed[:expires_at]
    }
    if include_file_meta
      payload[:filename] = file.filename.to_s
      payload[:byte_size] = file.byte_size
      payload[:content_type] = file.content_type.presence || default_content_type
    end
    payload
  end

  private

  def sync_campus_from_student
    self.campus_id = student.campus_id if student.present?
  end
end
