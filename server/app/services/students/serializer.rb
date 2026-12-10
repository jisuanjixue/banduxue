module Students
  # Canonical JSON serializer for Student records shared across Manager and Tutor endpoints.
  module Serializer
    module_function

    def call(student, today: Date.current)
      bindings = student.parent_student_bindings
      brief(student, today: today).merge(
        school_class_id: student.school_class_id,
        days_until_expiry: student.days_until_expiry(today: today),
        expiring_soon: student.expiring_soon?(today: today),
        archived_at: student.archived_at&.iso8601,
        bound_parent_count: bindings.size,
        max_parents: ParentStudentBinding::MAX_PARENTS_PER_STUDENT,
        has_primary_parent: bindings.any?(&:is_primary)
      )
    end

    # Single source of truth for lightweight student brief objects shared across
    # Attendance, Homework, DailyReports, and Manager Supervision responses.
    def brief(student, today: Date.current, include_contact_phone: false)
      payload = {
        id: student.id,
        full_name: student.full_name,
        nickname: student.nickname,
        grade: student.grade,
        campus_id: student.campus_id,
        campus_name: student.campus.name,
        school_class_name: student.school_class.full_name,
        care_group_id: student.care_group_id,
        care_group_name: student.care_group.name,
        lifecycle_status: student.effective_lifecycle_status(today: today),
        lifecycle_label: student.lifecycle_label(today: today),
        care_expires_on: student.care_expires_on.iso8601,
        habit_points_balance: student.habit_points_balance,
        habit_points_total_earned: student.habit_points_total_earned
      }
      payload[:campus_contact_phone] = student.campus.contact_phone if include_contact_phone
      payload
    end

    # Canonical warm read-only retention banner for expired students across Parent endpoints.
    def expired_readonly_notice(student, archive_label:, today: Date.current)
      return nil unless student.effective_lifecycle_status(today: today) == Student::EXPIRED

      {
        title: "温情留存只读模式",
        message: "#{student.nickname}的托管周期已于 #{student.care_expires_on.iso8601} 结束。您仍可随时翻阅#{archive_label}，如需续期恢复每日记录，请联系#{student.campus.name}（#{student.campus.contact_phone}）。",
        campus_name: student.campus.name,
        contact_phone: student.campus.contact_phone,
        care_expires_on: student.care_expires_on.iso8601
      }
    end
  end
end
