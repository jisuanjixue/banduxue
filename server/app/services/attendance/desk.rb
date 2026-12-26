module Attendance
  # Deep domain module owning the daily attendance & leave operational seam:
  # - Tutor daily roster ("接校日报") with same-campus cross-group coverage
  # - Single/batch Tutor check-in ("已安全到校") & check-out ("已离校") with post-commit WeChat notifications
  # - Bound-parent daily attendance read & timeline serialization
  # - Bound-parent online leave submission (WeChat moderated) & pre-arrival cancellation
  #
  # Consolidates the 4-table tutor roster item assembly, Access::Scope authorization,
  # Student#in_care_on? lifecycle checks, and ISO date validation behind one narrow interface.
  class Desk
    class << self
      # Builds the Tutor daily attendance roster payload ("接校日报") for the selected
      # CareGroup (defaulting to the Tutor's primary responsible group).
      def tutor_roster(user: nil, access: nil, care_group_id: nil, date: nil, today: Date.current)
        target_date = Input::IsoDate.parse!(
          date,
          default: today,
          code: "invalid_attendance_date"
        )
        scope = resolve_tutor_scope(user: user, access: access)
        actor = user || scope.user
        available_groups = scope.available_care_groups.to_a

        selected_group = resolve_selected_group!(
          scope: scope,
          available_groups: available_groups,
          requested_group_id: care_group_id
        )

        return empty_roster_payload(user: actor, date: target_date) if selected_group.nil?

        students = Student
          .in_care(today: today)
          .includes(:campus, :school_class, :care_group, :parent_student_bindings)
          .where(care_group_id: selected_group.id)
          .ordered(today: today)
          .to_a

        daily_states, items = build_tutor_roster_items(
          students: students,
          date: target_date,
          today: today
        )

        expiring_students = students
          .select { |s| s.expiring_soon?(today: today) }
          .map { |s| Students::Serializer.call(s, today: today) }

        # Surface expired students in the selected care group who still lack a primary parent
        # so tutors can issue a primary-parent invitation directly from the roster (Ticket 04).
        expired_uninvited_students = Student
          .effectively_expired(today: today)
          .includes(:campus, :school_class, :care_group, :parent_student_bindings)
          .where(care_group_id: selected_group.id)
          .ordered(today: today)
          .select { |s| s.parent_student_bindings.none?(&:is_primary) }
          .map { |s| Students::Serializer.call(s, today: today) }

        is_own = scope.own_care_group?(selected_group.id)
        {
          attendance_date: target_date.iso8601,
          current_operator: {
            id: actor.id,
            display_name: Display::Formatting.user_name(actor, fallback: "辅导老师")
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
          summary: Attendance::DailyState.summarize(daily_states),
          expiring_soon_students: expiring_students,
          expired_uninvited_students: expired_uninvited_students,
          items: items
        }
      end

      # Executes single or batch Tutor check-in ("已安全到校") transitions.
      def check_in!(student_ids:, batch:, user: nil, access: nil, attendance_date: nil, today: Date.current)
        execute_check_in_out!(
          action: AttendanceRecord::ARRIVED,
          user: user,
          access: access,
          student_ids: student_ids,
          batch: batch,
          attendance_date: attendance_date,
          today: today
        )
      end

      # Executes single or batch Tutor check-out ("已离校") transitions.
      def check_out!(student_ids:, batch:, user: nil, access: nil, attendance_date: nil, today: Date.current)
        execute_check_in_out!(
          action: AttendanceRecord::DEPARTED,
          user: user,
          access: access,
          student_ids: student_ids,
          batch: batch,
          attendance_date: attendance_date,
          today: today
        )
      end

      # Returns the bound parent's daily attendance summary & chronological timeline.
      def parent_attendance(access:, student_id:, date: nil, today: Date.current)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        target_date = Input::IsoDate.parse!(
          date,
          default: today,
          code: "invalid_attendance_date"
        )

        daily_state = Attendance::DailyState.load(student: student, date: target_date, today: today)
        Attendance::Serializers.parent_summary(daily_state)
      end

      # Submits or updates an active online leave request for an in_care bound student.
      # Returns { created: Boolean, payload: { leave_request:, attendance_summary: } }.
      def submit_leave!(access:, student_id:, reason:, attendance_date: nil, today: Date.current)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        access.ensure_student_in_care!(
          student,
          today: today,
          message: "仅“在托”学员可提交在线请假申请"
        )

        target_date = Input::IsoDate.parse!(
          attendance_date,
          default: today,
          code: "invalid_attendance_date"
        )
        if target_date < today
          raise ::DomainError.new(
            code: "invalid_attendance_date",
            message: "请假日期不能早于今日"
          )
        end

        cleaned_reason = reason.to_s.strip
        if cleaned_reason.length < 2 || cleaned_reason.length > 200
          raise ::DomainError.new(
            code: "invalid_leave_reason",
            message: "请假原因需填写 2 至 200 个字符"
          )
        end

        # Enforce WeChat content moderation before persisting parent-authored text.
        Security::ContentModerationGuard.verify_text!(
          content: cleaned_reason,
          user: access.user,
          scene: Security::ContentModerationGuard::SCENE_COMMENT
        )

        created = false
        leave = nil

        student.with_lock do
          state = Attendance::DailyState.load(student: student, date: target_date, today: today)
          if state.locked_by_arrival?
            raise ::DomainError.new(
              code: "already_arrived",
              message: "老师已确认学员安全到校，无法再提交当日请假"
            )
          end

          if state.active_leave.present?
            state.active_leave.update!(reason: cleaned_reason, requested_by_user: access.user)
            leave = state.active_leave
          else
            leave = student.leave_requests.create!(
              requested_by_user: access.user,
              attendance_date: target_date,
              reason: cleaned_reason,
              status: LeaveRequest::ACTIVE
            )
            created = true
          end
        end

        daily_state = Attendance::DailyState.load(student: student, date: target_date, today: today)
        {
          created: created,
          payload: {
            leave_request: Attendance::Serializers.leave_request(leave),
            attendance_summary: Attendance::Serializers.parent_summary(daily_state)
          }
        }
      end

      # Cancels an active online leave request prior to tutor arrival confirmation.
      def cancel_leave!(access:, student_id:, leave_request_id:, today: Date.current)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        access.ensure_student_in_care!(
          student,
          today: today,
          message: "仅“在托”学员可取消在线请假申请"
        )

        leave = student.leave_requests.find_by(id: leave_request_id)
        if leave.nil?
          raise ::DomainError.new(
            code: "leave_request_not_found",
            message: "未找到对应的请假申请记录",
            http_status: :not_found
          )
        end

        if leave.attendance_date < today
          raise ::DomainError.new(
            code: "invalid_attendance_date",
            message: "历史日期的请假记录不可取消"
          )
        end

        student.with_lock do
          leave.reload
          if leave.cancelled?
            raise ::DomainError.new(
              code: "leave_already_cancelled",
              message: "该请假申请已取消，无需重复操作"
            )
          end

          state = Attendance::DailyState.load(student: student, date: leave.attendance_date, today: today)
          if state.locked_by_arrival?
            raise ::DomainError.new(
              code: "already_arrived",
              message: "老师已确认学员到校，无法取消请假"
            )
          end

          leave.update!(
            status: LeaveRequest::CANCELLED,
            cancelled_by_user: access.user,
            cancelled_at: Time.current
          )
        end

        daily_state = Attendance::DailyState.load(student: student, date: leave.attendance_date, today: today)
        {
          leave_request: Attendance::Serializers.leave_request(leave),
          attendance_summary: Attendance::Serializers.parent_summary(daily_state)
        }
      end

      private

      def resolve_tutor_scope(user:, access:)
        access || Access::Scope.new(user: user, active_role: User::TUTOR)
      end

      def resolve_selected_group!(scope:, available_groups:, requested_group_id:)
        return scope.authorize_care_group!(requested_group_id) if requested_group_id.present?

        default_id = scope.responsible_care_group_ids.first
        available_groups.find { |g| g.id == default_id } || available_groups.first
      end

      # Single authoritative 4-table zero-N+1 assembler shared by tutor_roster and
      # check_in!/check_out! so roster cards and mutation responses never drift.
      def build_tutor_roster_items(students:, date:, today:)
        student_list = Array(students)
        return [ [], [] ] if student_list.empty?

        student_ids = student_list.map(&:id)
        states_by_student = Attendance::DailyState.load_batch(
          students: student_list,
          date: date,
          today: today,
          include_leave_actors: true
        )
        reports_by_student = DailyReport
          .where(student_id: student_ids, report_date: date)
          .index_by(&:student_id)
        pinned_notes_by_student = DailyReports::ParentEngagement.pinned_notes_for_students(
          student_ids: student_ids,
          target_date: date
        )

        daily_states = student_list.map { |student| states_by_student.fetch(student.id) }
        items = daily_states.map do |state|
          Attendance::Serializers.tutor_roster_item(
            state,
            daily_report: reports_by_student[state.student.id],
            pinned_next_day_note: pinned_notes_by_student[state.student.id]
          )
        end

        [ daily_states, items ]
      end

      def empty_roster_payload(user:, date:)
        {
          attendance_date: date.iso8601,
          current_operator: {
            id: user.id,
            display_name: Display::Formatting.user_name(user, fallback: "辅导老师")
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
          expired_uninvited_students: [],
          items: []
        }
      end

      def execute_check_in_out!(action:, user:, access:, student_ids:, batch:, attendance_date:, today:)
        target_date = Input::IsoDate.parse!(
          attendance_date,
          default: today,
          code: "invalid_attendance_date"
        )

        ids = Array(student_ids).map(&:to_i).select(&:positive?).uniq.sort
        if ids.empty?
          raise ::DomainError.new(
            code: "students_required",
            message: "请至少选择一名在托学员"
          )
        end

        scope = resolve_tutor_scope(user: user, access: access)
        actor = user || scope.user
        students = Student.includes(:campus, :school_class, :care_group, :parent_student_bindings)
          .where(id: ids)
          .order(:id)
          .to_a

        if students.size != ids.size
          raise ::DomainError.new(
            code: "student_not_found",
            message: "部分学员档案不存在",
            http_status: :not_found
          )
        end

        # Hard security guard: strictly forbid cross-campus attendance operations.
        students.each do |student|
          scope.authorize_student!(student, message: "严禁跨校区操作其他校区学员的出勤记录")
        end

        # Hard lifecycle guard: expired or archived students cannot receive attendance writes.
        if students.any? { |s| !s.in_care_on?(today: today) }
          raise ::DomainError.new(
            code: "student_not_in_care",
            message: "已到期或已归档学员不可新建或变更每日签到记录"
          )
        end

        updated_students = []
        skipped_items = []
        records_to_notify = []
        now = Time.current

        ActiveRecord::Base.transaction do
          students.each do |student|
            student.lock!
            active_leave = student.leave_requests.active.includes(:requested_by_user).find_by(attendance_date: target_date)
            record = student.attendance_records.find_by(attendance_date: target_date)
            is_cross_group = !scope.own_care_group?(student.care_group_id)

            outcome =
              if action == AttendanceRecord::ARRIVED
                apply_check_in!(
                  student: student,
                  record: record,
                  active_leave: active_leave,
                  target_date: target_date,
                  user: actor,
                  is_cross_group: is_cross_group,
                  now: now,
                  batch: batch
                )
              else
                apply_check_out!(
                  student: student,
                  record: record,
                  active_leave: active_leave,
                  user: actor,
                  is_cross_group: is_cross_group,
                  now: now,
                  batch: batch
                )
              end

            if outcome[:updated]
              updated_students << student
              records_to_notify << outcome[:record].id
            else
              skipped_items << outcome[:skipped]
            end
          end
        end

        # Dispatch async WeChat notifications strictly after transaction commits.
        records_to_notify.each do |record_id|
          Attendance::SendStatusNotificationJob.perform_later(
            attendance_record_id: record_id,
            event_type: action
          )
        end

        _states, updated_items = build_tutor_roster_items(
          students: updated_students,
          date: target_date,
          today: today
        )

        {
          attendance_date: target_date.iso8601,
          action: action,
          updated_count: updated_items.size,
          updated_items: updated_items,
          skipped_items: skipped_items
        }
      end

      def apply_check_in!(student:, record:, active_leave:, target_date:, user:, is_cross_group:, now:, batch:)
        if active_leave.present?
          return skip_or_raise!(
            student: student,
            code: "student_on_leave",
            message: "该学员今日已请假，无需办理到校签到",
            batch: batch
          )
        end

        if record&.arrived_or_departed?
          return skip_or_raise!(
            student: student,
            code: "invalid_attendance_transition",
            message: "该学员今日已完成到校签到",
            batch: batch
          )
        end

        target_record = record || student.attendance_records.build(
          campus_id: student.campus_id,
          care_group_id: student.care_group_id,
          attendance_date: target_date
        )
        target_record.assign_attributes(
          campus_id: student.campus_id,
          care_group_id: student.care_group_id,
          status: AttendanceRecord::ARRIVED,
          arrived_at: now,
          arrived_by_user: user,
          arrived_is_cross_group: is_cross_group,
          operator_user: user
        )
        target_record.save!

        { updated: true, record: target_record }
      end

      def apply_check_out!(student:, record:, active_leave:, user:, is_cross_group:, now:, batch:)
        if active_leave.present? && !record&.arrived?
          return skip_or_raise!(
            student: student,
            code: "student_on_leave",
            message: "该学员今日已请假，无法办理离校签退",
            batch: batch
          )
        end

        if record&.departed?
          return skip_or_raise!(
            student: student,
            code: "invalid_attendance_transition",
            message: "该学员今日已完成离校签退",
            batch: batch
          )
        end

        unless record&.arrived?
          return skip_or_raise!(
            student: student,
            code: "invalid_attendance_transition",
            message: "请先确认学员已安全到校后再办理离校签退",
            batch: batch
          )
        end

        record.update!(
          status: AttendanceRecord::DEPARTED,
          departed_at: now,
          departed_by_user: user,
          departed_is_cross_group: is_cross_group,
          operator_user: user
        )

        { updated: true, record: record }
      end

      def skip_or_raise!(student:, code:, message:, batch:)
        raise ::DomainError.new(code: code, message: message) unless batch

        {
          updated: false,
          skipped: {
            student_id: student.id,
            nickname: student.nickname,
            code: code,
            reason: message
          }
        }
      end
    end
  end
end
