require "securerandom"

class ParentBindingInvitation < ApplicationRecord
  PRIMARY_PARENT = "primary_parent"
  FAMILY_MEMBER = "family_member"
  INVITATION_TYPES = [ PRIMARY_PARENT, FAMILY_MEMBER ].freeze

  belongs_to :student
  belongs_to :issued_by_user, class_name: "User"

  before_validation :assign_token, on: :create

  validates :invitation_type, inclusion: { in: INVITATION_TYPES }
  validates :token, presence: true, uniqueness: true
  validates :expires_at, presence: true
  validates :max_uses, numericality: { only_integer: true, greater_than: 0 }
  validates :used_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  def expired?(now: Time.current)
    expires_at <= now
  end

  def exhausted?
    used_count >= max_uses
  end

  def revoked?
    revoked_at.present?
  end

  def usable?(now: Time.current)
    !revoked? && !expired?(now: now) && !exhausted?
  end

  private

  def assign_token
    self.token ||= SecureRandom.urlsafe_base64(24)
  end
end
