module Students
  # Read-only query module backing Manager's Student enrollment & renewal dashboard.
  # Uses Student's real-time effective lifecycle scopes without firing DB UPDATEs on GET.
  class ManagerIndexQuery
    def self.call(access: nil, campus_id: nil, care_group_id: nil, school_class_id: nil, lifecycle_status: nil, expiring_soon: false, today: Date.current)
      base_scope = (access ? access.students : Student.all)
        .includes(:campus, :school_class, :care_group, :parent_student_bindings)

      if campus_id.present?
        access&.authorize_campus!(campus_id.to_i)
        base_scope = base_scope.where(campus_id: campus_id)
      end
      if care_group_id.present?
        access&.authorize_care_group!(care_group_id.to_i)
        base_scope = base_scope.where(care_group_id: care_group_id)
      end
      if school_class_id.present?
        access&.authorize_school_class!(school_class_id.to_i)
        base_scope = base_scope.where(school_class_id: school_class_id)
      end

      all_students = base_scope.ordered(today: today).to_a

      filtered = all_students
      if lifecycle_status.present?
        status_str = lifecycle_status.to_s
        filtered = filtered.select { |s| s.effective_lifecycle_status(today: today) == status_str }
      end
      if ActiveModel::Type::Boolean.new.cast(expiring_soon)
        filtered = filtered.select { |s| s.expiring_soon?(today: today) }
      end

      expiring_list = all_students.select { |s| s.expiring_soon?(today: today) }

      {
        students: filtered.map { |s| Students::Serializer.call(s, today: today) },
        expiring_soon_students: expiring_list.map { |s| Students::Serializer.call(s, today: today) },
        summary: {
          total_count: all_students.size,
          in_care_count: all_students.count { |s| s.effective_lifecycle_status(today: today) == Student::IN_CARE },
          expired_count: all_students.count { |s| s.effective_lifecycle_status(today: today) == Student::EXPIRED },
          archived_count: all_students.count { |s| s.effective_lifecycle_status(today: today) == Student::ARCHIVED },
          expiring_soon_count: expiring_list.size
        }
      }
    end
  end
end
