class UserRole < ApplicationRecord
  belongs_to :user

  validates :role, inclusion: { in: User::ASSIGNABLE_ROLES }
  validates :role, uniqueness: { scope: :user_id }
end
