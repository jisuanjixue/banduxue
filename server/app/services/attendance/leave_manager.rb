module Attendance
  # Handles Parent online leave submission and cancellation with lifecycle,
  # arrival-lock, date-boundary, and WechatGateway UGC moderation invariants.
  class LeaveManager
    def self.submit!(student:, user:, reason:, attendance_date: nil, today: Date.current)
      Student.refresh_expired_statuses!(today: today)
      student.reload

      unless student.lifecycle_status == Student::IN_CARE
        raise Attendance::DomainError.new(
          code: "student_not_in_care",
          message: "仅“在托”学员可提交在线请假申请"
        )
      end

      target_date = Attendance::DateParser.parse!(attendance_date, default: today)
      if target_date < today
        raise Attendance::DomainError.new(
          code: "invalid_attendance_date",
          message: "请假日期不能早于今日"
        )
      end

      cleaned_reason = reason.to_s.strip
      if cleaned_reason.length < 2 || cleaned_reason.length > 200
        raise Attendance::DomainError.new(
          code: "invalid_leave_reason",
          message: "请假原因需填写 2 至 200 个字符"
        )
      end

      Security::ContentModerationGuard.verify_text!(
        content: cleaned_reason,
        user: user,
        scene: Security::ContentModerationGuard::SCENE_COMMENT
      )

      created = false
      leave = nil

      student.with_lock do
        record = student.attendance_records.find_by(attendance_date: target_date)
        if record&.arrived_or_departed?
          raise Attendance::DomainError.new(
            code: "already_arrived",
            message: "老师已确认学员安全到校，无法再提交当日请假"
          )
        end

        existing = student.leave_requests.active.find_by(attendance_date: target_date)
        if existing
          existing.update!(reason: cleaned_reason, requested_by_user: user)
          leave = existing
        else
          leave = student.leave_requests.create!(
            requested_by_user: user,
            attendance_date: target_date,
            reason: cleaned_reason,
            status: LeaveRequest::ACTIVE
          )
          created = true
        end
      end

      { leave_request: leave, created: created, attendance_date: target_date }
    end

    def self.cancel!(student:, leave_request_id:, user:, today: Date.current)
      Student.refresh_expired_statuses!(today: today)
      student.reload

      unless student.lifecycle_status == Student::IN_CARE
        raise Attendance::DomainError.new(
          code: "student_not_in_care",
          message: "仅“在托”学员可取消在线请假申请"
        )
      end

      leave = student.leave_requests.find_by(id: leave_request_id)
      if leave.nil?
        raise Attendance::DomainError.new(
          code: "leave_request_not_found",
          message: "未找到对应的请假申请记录",
          http_status: :not_found
        )
      end

      if leave.attendance_date < today
        raise Attendance::DomainError.new(
          code: "invalid_attendance_date",
          message: "历史日期的请假记录不可取消"
        )
      end

      student.with_lock do
        leave.reload
        if leave.cancelled?
          raise Attendance::DomainError.new(
            code: "leave_already_cancelled",
            message: "该请假申请已取消，无需重复操作"
          )
        end

        record = student.attendance_records.find_by(attendance_date: leave.attendance_date)
        if record&.arrived_or_departed?
          raise Attendance::DomainError.new(
            code: "already_arrived",
            message: "老师已确认学员到校，无法取消请假"
          )
        end

        leave.update!(
          status: LeaveRequest::CANCELLED,
          cancelled_by_user: user,
          cancelled_at: Time.current
        )
      end

      leave
    end
  end
end
