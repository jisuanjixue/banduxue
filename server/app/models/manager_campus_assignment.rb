# Authorizes a Manager user for one or more specific direct Campuses.
# When a Manager has no ManagerCampusAssignment rows at all, Access::Scope treats them
# as full-brand owner (`brand_owner? == true`); when >= 1 rows exist, access is strictly
# confined to active assigned campuses.
class ManagerCampusAssignment < ApplicationRecord
  belongs_to :user
  belongs_to :campus

  scope :active, -> { where(active: true) }

  validates :campus_id, uniqueness: { scope: :user_id, message: "该管理员已授权该校区" }
end
