class User < ApplicationRecord
  MANAGER = "manager"
  TUTOR = "tutor"
  PARENT = "parent"
  GUEST = "guest"

  ASSIGNABLE_ROLES = [ MANAGER, TUTOR, PARENT ].freeze
  ALL_ROLES = [ MANAGER, TUTOR, PARENT, GUEST ].freeze

  has_many :user_roles, dependent: :destroy
  has_many :user_sessions, dependent: :destroy
  has_many :tutor_assignments, dependent: :destroy
  has_many :parent_student_bindings, dependent: :destroy
  has_many :bound_students, through: :parent_student_bindings, source: :student

  before_validation :normalize_phone_number

  validates :phone_number,
    presence: true,
    uniqueness: true,
    format: { with: /\A1\d{10}\z/, message: "必须为有效 11 位大陆手机号" }
  validates :active_role, inclusion: { in: ALL_ROLES }

  def self.normalize_phone(raw_phone)
    raw_phone.to_s.strip.gsub(/\A\+?86/, "")
  end

  # Returns the ordered list of perspectives this user can switch into.
  # Respects preloaded user_roles to prevent N+1 SQL queries on list endpoints.
  # Unmatched users with no active internal/family roles default to ["guest"].
  def available_roles
    active_roles =
      if user_roles.loaded?
        user_roles.select(&:active?).map(&:role)
      else
        user_roles.where(active: true).pluck(:role)
      end
    ordered = ASSIGNABLE_ROLES & active_roles
    ordered.empty? ? [ GUEST ] : ordered
  end

  def holds_role?(role)
    available_roles.include?(role.to_s)
  end

  def resolved_active_role
    roles = available_roles
    roles.include?(active_role) ? active_role : roles.first
  end

  def masked_phone
    return "" if phone_number.blank? || phone_number.length < 7

    "#{phone_number[0, 3]}****#{phone_number[-4, 4]}"
  end

  def display_label
    return display_name if display_name.present?

    Identity::WorkspaceNavigation.for_role(resolved_active_role)[:default_display_name]
  end

  private

  def normalize_phone_number
    self.phone_number = self.class.normalize_phone(phone_number)
  end
end
