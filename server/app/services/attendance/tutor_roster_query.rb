module Attendance
  # Builds the Tutor daily attendance roster payload ("接校日报"):
  # - Defaults to the Tutor's primary responsible care group
  # - Allows switching to any care group within the Tutor's authorized campus(es)
  # - Strictly blocks cross-campus care groups
  # - Excludes expired and archived students from daily check-in cards
  class TutorRosterQuery
    def self.call(user:, care_group_id: nil, date: nil, today: Date.current)
      Student.refresh_expired_statuses!(today: today)
      target_date = Attendance::DateParser.parse!(date, default: today)
      scope = Attendance::TutorScope.new(user)
      available_groups = scope.available_care_groups.to_a

      selected_group = resolve_selected_group!(
        scope: scope,
        available_groups: available_groups,
        requested_group_id: care_group_id
      )

      if selected_group.nil?
        return empty_payload(user: user, date: target_date)
      end

      students = Student
        .in_care
        .includes(:campus, :school_class, :care_group, :parent_student_bindings)
        .where(care_group_id: selected_group.id)
        .ordered
        .to_a

      student_ids = students.map(&:id)
      records_by_student = AttendanceRecord
        .includes(:arrived_by_user, :departed_by_user, :operator_user)
        .where(student_id: student_ids, attendance_date: target_date)
        .index_by(&:student_id)
      leaves_by_student = LeaveRequest
        .active
        .includes(:requested_by_user)
        .where(student_id: student_ids, attendance_date: target_date)
        .index_by(&:student_id)

      items = students.map do |student|
        Attendance::Serializers.tutor_roster_item(
          student: student,
          date: target_date,
          attendance_record: records_by_student[student.id],
          active_leave: leaves_by_student[student.id],
          today: today
        )
      end

      expiring_students = students
        .select { |s| s.expiring_soon?(today: today) }
        .map { |s| Students::Serializer.call(s, today: today) }

      is_own = scope.own_care_group?(selected_group.id)
      {
        attendance_date: target_date.iso8601,
        current_operator: {
          id: user.id,
          display_name: Attendance::Serializers.user_name(user, fallback: "辅导老师")
        },
        selected_care_group: {
          id: selected_group.id,
          name: selected_group.name,
          grade_band_description: selected_group.grade_band_description,
          campus_id: selected_group.campus_id,
          campus_name: selected_group.campus.name,
          is_own_group: is_own,
          is_cross_group_cover: !is_own
        },
        available_care_groups: available_groups.map do |group|
          {
            id: group.id,
            name: group.name,
            campus_id: group.campus_id,
            campus_name: group.campus.name,
            is_own_group: scope.own_care_group?(group.id)
          }
        end,
        summary: {
          total_in_care: items.size,
          pending_count: items.count { |i| i[:status] == Attendance::Serializers::STATUS_PENDING },
          leave_count: items.count { |i| i[:status] == Attendance::Serializers::STATUS_LEAVE },
          arrived_count: items.count { |i| i[:status] == Attendance::Serializers::STATUS_ARRIVED },
          departed_count: items.count { |i| i[:status] == Attendance::Serializers::STATUS_DEPARTED }
        },
        expiring_soon_students: expiring_students,
        items: items
      }
    end

    def self.resolve_selected_group!(scope:, available_groups:, requested_group_id:)
      if requested_group_id.present?
        group = CareGroup.includes(:campus).find_by(id: requested_group_id)
        if group.nil? || !scope.campus_allowed?(group.campus_id)
          raise Attendance::DomainError.new(
            code: "campus_access_denied",
            message: "当前辅导老师无权查看或代管其他校区的晚托组",
            http_status: :forbidden
          )
        end
        return group
      end

      default_id = scope.responsible_group_ids.first
      available_groups.find { |g| g.id == default_id } || available_groups.first
    end
    private_class_method :resolve_selected_group!

    def self.empty_payload(user:, date:)
      {
        attendance_date: date.iso8601,
        current_operator: {
          id: user.id,
          display_name: Attendance::Serializers.user_name(user, fallback: "辅导老师")
        },
        selected_care_group: nil,
        available_care_groups: [],
        summary: {
          total_in_care: 0,
          pending_count: 0,
          leave_count: 0,
          arrived_count: 0,
          departed_count: 0
        },
        expiring_soon_students: [],
        items: []
      }
    end
    private_class_method :empty_payload
  end
end
