# Append-only audit trail recording same-brand cross-campus student transfers
# along with atomically migrated V2.5 learning-loop record counts.
class StudentCampusTransfer < ApplicationRecord
  include AppendOnlyRecord

  MAX_REASON_LENGTH = 200

  belongs_to :student
  belongs_to :from_campus, class_name: "Campus"
  belongs_to :to_campus, class_name: "Campus"
  belongs_to :from_school_class, class_name: "SchoolClass"
  belongs_to :to_school_class, class_name: "SchoolClass"
  belongs_to :from_care_group, class_name: "CareGroup"
  belongs_to :to_care_group, class_name: "CareGroup"
  belongs_to :transferred_by_user, class_name: "User"

  validates :reason, length: { maximum: MAX_REASON_LENGTH }
  validates :transferred_at, presence: true
end
