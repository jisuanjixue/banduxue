class CareGroup < ApplicationRecord
  belongs_to :campus
  belongs_to :lead_tutor_user, class_name: "User", optional: true
  has_many :students, dependent: :restrict_with_error

  before_validation :normalize_fields

  validates :name, presence: true, length: { maximum: 60 }
  validates :name, uniqueness: { scope: :campus_id, message: "该校区下已存在同名的晚托组" }
  validates :grade_band_description, length: { maximum: 120 }
  validate :lead_tutor_must_be_active_campus_tutor

  scope :ordered, -> { order(id: :asc) }

  # Batch-resolves responsible tutors (lead tutor first, then active TutorAssignments)
  # for a collection of CareGroups in one query, preferring TutorAssignment#tutor_name.
  def self.responsible_tutors_by_group_id(care_groups)
    groups = Array(care_groups)
    return {} if groups.empty?

    campus_ids = groups.map(&:campus_id).uniq
    active_assignments = TutorAssignment
      .active
      .includes(:user)
      .where(campus_id: campus_ids)
      .ordered
      .to_a

    assignments_by_group = active_assignments.group_by(&:care_group_id)
    assignments_by_campus_user = active_assignments.index_by { |a| [ a.campus_id, a.user_id ] }

    groups.each_with_object({}) do |group, map|
      tutors = []
      seen_user_ids = {}

      if group.lead_tutor_user.present?
        seen_user_ids[group.lead_tutor_user_id] = true
        lead_assignment = assignments_by_campus_user[[ group.campus_id, group.lead_tutor_user_id ]]
        lead_name = lead_assignment&.tutor_name.presence ||
          Display::Formatting.user_name(group.lead_tutor_user, fallback: "辅导老师")
        tutors << {
          id: group.lead_tutor_user_id,
          display_name: lead_name,
          is_lead: true
        }
      end

      assignments_by_group.fetch(group.id, []).each do |assignment|
        next if assignment.user_id.present? && seen_user_ids[assignment.user_id]

        seen_user_ids[assignment.user_id] = true if assignment.user_id.present?
        name = assignment.tutor_name.presence ||
          Display::Formatting.user_name(assignment.user, fallback: "辅导老师")
        tutors << {
          id: assignment.user_id,
          display_name: name,
          is_lead: false
        }
      end

      map[group.id] = tutors
    end
  end

  def self.format_tutor_names(tutors)
    list = Array(tutors)
    return "暂未指派老师" if list.empty?

    list.map { |t| t[:display_name] }.join("、")
  end

  private

  def normalize_fields
    self.name = name.to_s.strip
    self.grade_band_description = grade_band_description.to_s.strip
  end

  def lead_tutor_must_be_active_campus_tutor
    return if lead_tutor_user_id.blank?

    if lead_tutor_user.nil?
      errors.add(:lead_tutor_user_id, "所选主教辅导老师不存在")
      return
    end

    unless TutorAssignment.where(campus_id: campus_id, user_id: lead_tutor_user_id, active: true).exists?
      errors.add(:lead_tutor_user_id, "主教辅导老师必须是当前校区已启用的白名单辅导老师")
    end
  end
end
