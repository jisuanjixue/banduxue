module Attendance
  # Executes single or batch check-in ("已安全到校") and check-out ("已离校")
  # transitions for a Tutor, enforcing campus boundaries, in_care lifecycle,
  # leave-status guards, cross-group operator audit, and post-commit notifications.
  class CheckInOutService
    def self.check_in!(user:, student_ids:, batch:, access: nil, attendance_date: nil, today: Date.current)
      execute!(
        action: AttendanceRecord::ARRIVED,
        user: user,
        access: access,
        student_ids: student_ids,
        batch: batch,
        attendance_date: attendance_date,
        today: today
      )
    end

    def self.check_out!(user:, student_ids:, batch:, access: nil, attendance_date: nil, today: Date.current)
      execute!(
        action: AttendanceRecord::DEPARTED,
        user: user,
        access: access,
        student_ids: student_ids,
        batch: batch,
        attendance_date: attendance_date,
        today: today
      )
    end

    def self.execute!(action:, user:, access:, student_ids:, batch:, attendance_date:, today:)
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

      scope = access || Access::Scope.new(user: user, active_role: User::TUTOR)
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

      updated_pairs = []
      skipped_items = []
      records_to_notify = []
      now = Time.current

      ActiveRecord::Base.transaction do
        students.each do |student|
          student.lock!
          active_leave = student.leave_requests.active.includes(:requested_by_user).find_by(attendance_date: target_date)
          record = student.attendance_records.find_by(attendance_date: target_date)
          is_cross_group = !scope.own_care_group?(student.care_group_id)

          if action == AttendanceRecord::ARRIVED
            outcome = apply_check_in!(
              student: student,
              record: record,
              active_leave: active_leave,
              target_date: target_date,
              user: user,
              is_cross_group: is_cross_group,
              now: now,
              batch: batch
            )
          else
            outcome = apply_check_out!(
              student: student,
              record: record,
              active_leave: active_leave,
              user: user,
              is_cross_group: is_cross_group,
              now: now,
              batch: batch
            )
          end

          if outcome[:updated]
            updated_pairs << [ student, outcome[:record], active_leave ]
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

      # Batch-load daily states, reports, and pinned next-day notes with zero N+1 queries.
      updated_students = updated_pairs.map(&:first)
      updated_student_ids = updated_students.map(&:id)
      states_by_student = Attendance::DailyState.load_batch(
        students: updated_students,
        date: target_date,
        today: today,
        include_leave_actors: true
      )
      reports_by_student = DailyReport
        .where(student_id: updated_student_ids, report_date: target_date)
        .index_by(&:student_id)
      pinned_notes_by_student = DailyReports::ParentEngagement.pinned_notes_for_students(
        student_ids: updated_student_ids,
        target_date: target_date
      )

      updated_items = updated_students.map do |student|
        Attendance::Serializers.tutor_roster_item(
          states_by_student.fetch(student.id),
          daily_report: reports_by_student[student.id],
          pinned_next_day_note: pinned_notes_by_student[student.id]
        )
      end

      {
        attendance_date: target_date.iso8601,
        action: action,
        updated_count: updated_items.size,
        updated_items: updated_items,
        skipped_items: skipped_items
      }
    end
    private_class_method :execute!

    def self.apply_check_in!(student:, record:, active_leave:, target_date:, user:, is_cross_group:, now:, batch:)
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
    private_class_method :apply_check_in!

    def self.apply_check_out!(student:, record:, active_leave:, user:, is_cross_group:, now:, batch:)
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
    private_class_method :apply_check_out!

    def self.skip_or_raise!(student:, code:, message:, batch:)
      unless batch
        raise ::DomainError.new(code: code, message: message)
      end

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
    private_class_method :skip_or_raise!
  end
end
