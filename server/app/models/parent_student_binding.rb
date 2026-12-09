class ParentStudentBinding < ApplicationRecord
  MAX_PARENTS_PER_STUDENT = 6

  belongs_to :student
  belongs_to :user
  belongs_to :invited_by_user, class_name: "User", optional: true

  before_validation :normalize_fields

  validates :relation_label, presence: true, length: { maximum: 20 }
  validates :user_id, uniqueness: { scope: :student_id, message: "该家长已绑定当前学员" }

  scope :ordered, -> { order(is_primary: :desc, id: :asc) }

  private

  def normalize_fields
    self.relation_label = relation_label.to_s.strip
  end
end
