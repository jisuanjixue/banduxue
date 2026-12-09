require "digest"
require "securerandom"

class UserSession < ApplicationRecord
  SESSION_TTL = 14.days

  class RoleNotPermittedError < ::DomainError
    def initialize(message = "当前账号未开通该角色权限，无法切换视角")
      super(code: "role_not_permitted", message: message, http_status: :forbidden)
    end
  end

  belongs_to :user

  validates :token_digest, presence: true, uniqueness: true
  validates :active_role, inclusion: { in: User::ALL_ROLES }
  validates :expires_at, presence: true

  scope :active, -> { where(revoked_at: nil).where("expires_at > ?", Time.current) }

  # Issues a new session and returns [session, raw_token].
  # Only the SHA-256 digest is persisted so leaked DB dumps cannot forge sessions.
  def self.issue_for!(user:, active_role:)
    raw_token = SecureRandom.urlsafe_base64(32)
    session = create!(
      user: user,
      token_digest: digest(raw_token),
      active_role: active_role,
      expires_at: SESSION_TTL.from_now
    )
    [ session, raw_token ]
  end

  def self.authenticate(raw_token)
    return nil if raw_token.blank?

    active.includes(user: :user_roles).find_by(token_digest: digest(raw_token.to_s))
  end

  def self.digest(raw_token)
    Digest::SHA256.hexdigest(raw_token)
  end

  def switch_active_role!(target_role)
    role_str = target_role.to_s
    unless user.holds_role?(role_str)
      raise RoleNotPermittedError, "当前账号未开通该角色权限，无法切换视角"
    end

    transaction do
      update!(active_role: role_str)
      user.update!(active_role: role_str)
    end
  end

  def revoke!
    update!(revoked_at: Time.current)
  end
end
