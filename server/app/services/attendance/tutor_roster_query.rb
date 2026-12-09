module Attendance
  # Builds the Tutor daily attendance roster payload ("接校日报"):
  # - Defaults to the Tutor's primary responsible care group
  # - Allows switching to any care group within the Tutor's authorized campus(es)
  # - Strictly blocks cross-campus care groups
  # - Excludes expired and archived students from daily check-in cards
  class TutorRosterQuery
    def self.call(user:, access: nil, care_group_id: nil, date: nil, today: Date.current)
      target_date = Input::IsoDate.parse!(
        date,
        default: today,
        code: "invalid_attendance_date"
      )
      scope = access || Access::Scope.new(user: user, active_role: User::TUTOR)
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
        .in_care(today: today)
        .includes(:campus, :school_class, :care_group, :parent_student_bindings)
        .where(care_group_id: selected_group.id)
        .ordered(today: today)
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
      reports_by_student = DailyReport
        .where(student_id: student_ids, report_date: target_date)
        .index_by(&:student_id)
      pinned_notes_by_student = DailyReports::ParentEngagement.pinned_notes_for_students(
        student_ids: student_ids,
        target_date: target_date
      )

      daily_states = students.map do |student|
        Attendance::DailyState.new(
          student: student,
          date: target_date,
          today: today,
          attendance_record: records_by_student[student.id],
          active_leave: leaves_by_student[student.id]
        )
      end

      items = daily_states.map do |state|
        Attendance::Serializers.tutor_roster_item(
          state,
          daily_report: reports_by_student[state.student.id],
          pinned_next_day_note: pinned_notes_by_student[state.student.id]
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
          display_name: Attendance::DailyState.user_name(user, fallback: "辅导老师")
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
          total_in_care: daily_states.size,
          pending_count: daily_states.count { |s| s.status == Attendance::DailyState::STATUS_PENDING },
          leave_count: daily_states.count { |s| s.status == Attendance::DailyState::STATUS_LEAVE },
          arrived_count: daily_states.count { |s| s.status == Attendance::DailyState::STATUS_ARRIVED },
          departed_count: daily_states.count { |s| s.status == Attendance::DailyState::STATUS_DEPARTED }
        },
        expiring_soon_students: expiring_students,
        items: items
      }
    end

    def self.resolve_selected_group!(scope:, available_groups:, requested_group_id:)
      return scope.authorize_care_group!(requested_group_id) if requested_group_id.present?

      default_id = scope.responsible_care_group_ids.first
      available_groups.find { |g| g.id == default_id } || available_groups.first
    end
    private_class_method :resolve_selected_group!

    def self.empty_payload(user:, date:)
      {
        attendance_date: date.iso8601,
        current_operator: {
          id: user.id,
          display_name: Attendance::DailyState.user_name(user, fallback: "辅导老师")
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
