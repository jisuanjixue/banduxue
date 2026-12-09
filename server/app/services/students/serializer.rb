module Students
  # Canonical JSON serializer for Student records shared across Manager and Tutor endpoints.
  module Serializer
    module_function

    def call(student, today: Date.current)
      {
        id: student.id,
        campus_id: student.campus_id,
        campus_name: student.campus.name,
        school_class_id: student.school_class_id,
        school_class_name: student.school_class.full_name,
        care_group_id: student.care_group_id,
        care_group_name: student.care_group.name,
        full_name: student.full_name,
        nickname: student.nickname,
        grade: student.grade,
        care_expires_on: student.care_expires_on.iso8601,
        lifecycle_status: student.lifecycle_status,
        lifecycle_label: student.lifecycle_label,
        days_until_expiry: student.days_until_expiry(today: today),
        expiring_soon: student.expiring_soon?(today: today),
        archived_at: student.archived_at&.iso8601
      }
    end
  end
end
