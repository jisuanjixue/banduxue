module Attendance
  # Computes a Tutor's authorized campuses and directly responsible care groups
  # (union of active TutorAssignment care groups and lead-tutor care groups).
  class TutorScope
    attr_reader :user, :allowed_campus_ids, :responsible_group_ids

    def initialize(user)
      @user = user
      assignments = user.tutor_assignments.active.ordered
      @allowed_campus_ids = assignments.map(&:campus_id).uniq
      assigned_group_ids = assignments.filter_map(&:care_group_id)
      lead_group_ids =
        if @allowed_campus_ids.any?
          CareGroup.where(campus_id: @allowed_campus_ids, lead_tutor_user_id: user.id).pluck(:id)
        else
          []
        end
      @responsible_group_ids = (assigned_group_ids + lead_group_ids).uniq
    end

    def campus_allowed?(campus_id)
      allowed_campus_ids.include?(campus_id)
    end

    def own_care_group?(care_group_id)
      responsible_group_ids.include?(care_group_id)
    end

    def available_care_groups
      return CareGroup.none if allowed_campus_ids.empty?

      CareGroup.includes(:campus).where(campus_id: allowed_campus_ids).ordered
    end
  end
end
