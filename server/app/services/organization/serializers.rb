module Organization
  # Canonical JSON serializers shared across Manager and Tutor organization endpoints
  # so Campus, SchoolClass, CareGroup, and TutorAssignment shapes never drift.
  module Serializers
    module_function

    def campus_status_label(status)
      status == "open" ? "营业中" : "暂停营业"
    end

    def campus(campus)
      {
        id: campus.id,
        name: campus.name,
        address: campus.address,
        contact_phone: campus.contact_phone,
        status: campus.status,
        status_label: campus_status_label(campus.status),
        school_class_count: campus.school_classes.size,
        care_group_count: campus.care_groups.size
      }
    end

    def school_class(school_class)
      {
        id: school_class.id,
        campus_id: school_class.campus_id,
        school_name: school_class.school_name,
        grade: school_class.grade,
        class_number: school_class.class_number,
        full_name: school_class.full_name
      }
    end

    def care_group(care_group, assigned_group_ids: nil)
      lead = care_group.lead_tutor_user
      payload = {
        id: care_group.id,
        campus_id: care_group.campus_id,
        name: care_group.name,
        grade_band_description: care_group.grade_band_description,
        lead_tutor_user_id: care_group.lead_tutor_user_id,
        lead_tutor_name: lead&.display_label,
        lead_tutor_phone: lead&.masked_phone
      }
      payload[:is_primary] = assigned_group_ids.include?(care_group.id) unless assigned_group_ids.nil?
      payload
    end

    def tutor_assignment(assignment)
      {
        id: assignment.id,
        user_id: assignment.user_id,
        tutor_name: assignment.tutor_name,
        phone_number: assignment.phone_number,
        masked_phone: assignment.user.masked_phone,
        campus_id: assignment.campus_id,
        campus_name: assignment.campus.name,
        care_group_id: assignment.care_group_id,
        care_group_name: assignment.care_group&.name,
        active: assignment.active,
        status_label: assignment.active ? "已启用" : "已停用",
        user_roles: assignment.user.available_roles
      }
    end
  end
end
