module DailyReports
  # Deep domain module owning the DailyReport lifecycle for both staff (Tutor / Manager)
  # and bound Parents:
  # - Private photo (1..3) and voice capture with WeChat content safety
  # - Async grade-band AI draft generation + 15s timeout fallback & standard template fill
  # - Strict human-in-the-loop confirm_send! gate (zero parent visibility/push before sent)
  # - Historical read-only parent viewing even after student transitions to expired
  class Manager
    class << self
      def staff_workspace(access:, student_id:, report_date: Date.current)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        report = find_report(student: student, report_date: report_date)
        build_staff_payload(student: student, report_date: report_date, report: report)
      end

      def add_photo!(access:, actor:, student_id:, report_date:, uploaded_file:, is_handwriting_sample: false, contains_mistake: false)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)
        if uploaded_file.blank?
          raise DomainError.new(code: "missing_file", message: "请先选择或拍摄学员作业照片")
        end

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        if report.daily_report_photos.count >= DailyReport::MAX_PHOTOS
          raise DomainError.new(
            code: "max_photos_exceeded",
            message: "每份每日学情日报最多上传 #{DailyReport::MAX_PHOTOS} 张作业照片"
          )
        end

        asset = Media::PrivateMediaUploader.call(
          user: actor,
          access: access,
          uploaded_file: uploaded_file,
          category: "homework",
          student_id: student.id
        )

        ActiveRecord::Base.transaction do
          report.lock!
          ensure_not_sent!(report)
          if report.daily_report_photos.count >= DailyReport::MAX_PHOTOS
            raise DomainError.new(
              code: "max_photos_exceeded",
              message: "每份每日学情日报最多上传 #{DailyReport::MAX_PHOTOS} 张作业照片"
            )
          end

          next_pos = (report.daily_report_photos.maximum(:position) || 0) + 1
          report.daily_report_photos.create!(
            media_asset: asset,
            is_handwriting_sample: cast_bool(is_handwriting_sample),
            contains_mistake: cast_bool(contains_mistake),
            position: next_pos
          )
          report.update!(operator_user: actor)
        end

        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id))
      end

      def update_photo!(access:, actor:, student_id:, photo_id:, is_handwriting_sample: nil, contains_mistake: nil)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

        photo = DailyReportPhoto.joins(:daily_report)
          .where(daily_reports: { student_id: student.id })
          .find(photo_id)
        report = photo.daily_report
        ensure_not_sent!(report)

        attrs = {}
        attrs[:is_handwriting_sample] = cast_bool(is_handwriting_sample) unless is_handwriting_sample.nil?
        attrs[:contains_mistake] = cast_bool(contains_mistake) unless contains_mistake.nil?
        photo.update!(attrs) if attrs.any?
        report.update!(operator_user: actor)

        build_staff_payload(student: student, report_date: report.report_date, report: reload_report(report.id))
      end

      def remove_photo!(access:, actor:, student_id:, photo_id:)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

        photo = DailyReportPhoto.joins(:daily_report)
          .where(daily_reports: { student_id: student.id })
          .find(photo_id)
        report = photo.daily_report
        ensure_not_sent!(report)

        photo.destroy!
        report.update!(operator_user: actor)

        build_staff_payload(student: student, report_date: report.report_date, report: reload_report(report.id))
      end

      def attach_voice!(access:, actor:, student_id:, report_date:, uploaded_file:)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)
        if uploaded_file.blank?
          raise DomainError.new(code: "missing_file", message: "请先按住录制口语点评语音")
        end

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        asset = Media::PrivateMediaUploader.call(
          user: actor,
          access: access,
          uploaded_file: uploaded_file,
          category: "voice_comment",
          student_id: student.id
        )

        report.update!(voice_media_asset: asset, operator_user: actor)
        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id))
      end

      def enqueue_generate!(access:, actor:, student_id:, report_date:, tutor_notes: nil)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

        if !tutor_notes.nil? && tutor_notes.to_s.strip.present?
          Security::ContentModerationGuard.verify_text!(content: tutor_notes, user: actor)
        end

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        update_attrs = {
          status: DailyReport::STATUS_AI_GENERATING,
          ai_fallback_reason: nil,
          ai_fallback_message: nil,
          operator_user: actor
        }
        update_attrs[:tutor_notes] = tutor_notes.to_s.strip unless tutor_notes.nil?
        report.update!(update_attrs)

        DailyReports::GenerateDraftJob.perform_later(daily_report_id: report.id)

        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id))
      end

      def apply_standard_template!(access:, actor:, student_id:, report_date:)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        hw_summary = Homework::StudentTaskManager.daily_summary(student: student, homework_date: report_date)
        attendance_record = AttendanceRecord.find_by(student_id: student.id, attendance_date: report_date)
        template = DailyReports::GradeBandTemplates.standard_template(
          student: student,
          homework_summary: hw_summary,
          attendance_record: attendance_record
        )

        report.update!(
          status: DailyReport::STATUS_READY_FOR_REVIEW,
          ai_highlight: template[:highlight],
          ai_detail: template[:detail],
          ai_advice: template[:advice],
          used_standard_template: true,
          ai_fallback_reason: nil,
          ai_fallback_message: nil,
          homework_summary_snapshot: hw_summary,
          operator_user: actor
        )

        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id))
      end

      def update_draft!(access:, actor:, student_id:, report_date:, tutor_notes: nil, ai_highlight: nil, ai_detail: nil, ai_advice: nil)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

        Security::ContentModerationGuard.verify_texts!(
          values: [ tutor_notes, ai_highlight, ai_detail, ai_advice ],
          user: actor
        )

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        attrs = { operator_user: actor }
        attrs[:tutor_notes] = tutor_notes.to_s.strip unless tutor_notes.nil?
        attrs[:ai_highlight] = ai_highlight.to_s.strip unless ai_highlight.nil?
        attrs[:ai_detail] = ai_detail.to_s.strip unless ai_detail.nil?
        attrs[:ai_advice] = ai_advice.to_s.strip unless ai_advice.nil?
        if report.status == DailyReport::STATUS_COLLECTING && attrs[:ai_highlight].present? && attrs[:ai_detail].present?
          attrs[:status] = DailyReport::STATUS_READY_FOR_REVIEW
        end
        report.update!(attrs)

        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id))
      end

      def confirm_send!(access:, actor:, student_id:, report_date:, ai_highlight: nil, ai_detail: nil, ai_advice: nil)
        student = load_and_authorize_staff_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student)

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        final_highlight = (ai_highlight.nil? ? report.ai_highlight : ai_highlight).to_s.strip
        final_detail = (ai_detail.nil? ? report.ai_detail : ai_detail).to_s.strip
        final_advice = (ai_advice.nil? ? report.ai_advice : ai_advice).to_s.strip

        if final_highlight.empty? || final_detail.empty?
          raise DomainError.new(
            code: "incomplete_report_content",
            message: "发送前请先完善“今日亮点”与“辅导详情”（可点击 AI 生成或填入标准评语模板）"
          )
        end

        Security::ContentModerationGuard.verify_texts!(
          values: [ final_highlight, final_detail, final_advice ],
          user: actor
        )

        hw_summary = Homework::StudentTaskManager.daily_summary(student: student, homework_date: report_date)

        ActiveRecord::Base.transaction do
          student.lock!
          report.lock!
          ensure_not_sent!(report)

          report.update!(
            status: DailyReport::STATUS_SENT,
            ai_highlight: final_highlight,
            ai_detail: final_detail,
            ai_advice: final_advice.presence || DailyReports::GradeBandTemplates::DEFAULT_ADVICE,
            ai_fallback_reason: nil,
            ai_fallback_message: nil,
            homework_summary_snapshot: hw_summary,
            operator_user: actor,
            sent_by_user: actor,
            sent_at: Time.current
          )
        end

        DailyReports::SendNotificationJob.perform_later(daily_report_id: report.id)

        reloaded = reload_report(report.id)
        build_staff_payload(student: student, report_date: report_date, report: reloaded)
      end

      def parent_index(access:, student_id:, date: nil)
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        target_date = date.present? ? Input::IsoDate.parse!(date, message: "日报日期格式无效，请使用 YYYY-MM-DD 格式") : nil

        sent_scope = DailyReport.sent
          .includes(:sent_by_user, :campus, :next_day_note_acknowledged_by_user, daily_report_photos: :media_asset)
          .where(student_id: student.id)
          .recent_first

        selected_report =
          if target_date.present?
            sent_scope.find_by(report_date: target_date)
          else
            sent_scope.first
          end

        if selected_report.present?
          record_first_read_if_needed!(
            report: selected_report,
            student: student,
            binding: binding_record,
            actor: access.user
          )
        end

        recent_reports = sent_scope.limit(30).to_a

        {
          student: DailyReports::Serializers.student_brief(student),
          requested_date: target_date&.iso8601,
          readonly_expired_notice: DailyReports::Serializers.expired_readonly_notice(student),
          report: selected_report ? DailyReports::Serializers.parent_report(
            selected_report,
            can_edit_next_day_note: can_edit_next_day_note?(student: student, report: selected_report)
          ) : nil,
          recent_reports: recent_reports.map { |r| DailyReports::Serializers.report_summary(r) }
        }
      end

      def parent_show(access:, student_id:, report_id:)
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        report = find_parent_sent_report!(student: student, report_id: report_id)

        record_first_read_if_needed!(
          report: report,
          student: student,
          binding: binding_record,
          actor: access.user
        )

        {
          student: DailyReports::Serializers.student_brief(student),
          readonly_expired_notice: DailyReports::Serializers.expired_readonly_notice(student),
          report: DailyReports::Serializers.parent_report(
            report,
            can_edit_next_day_note: can_edit_next_day_note?(student: student, report: report)
          )
        }
      end

      def react_as_parent!(access:, actor:, student_id:, report_id:, reaction:)
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        ensure_in_care!(
          student: student,
          message: "该学员当前未处于在托状态，历史每日学情日报仅支持只读浏览"
        )
        report = find_parent_sent_report!(student: student, report_id: report_id)

        cleaned = reaction.to_s.strip
        unless DailyReport::PARENT_REACTIONS.include?(cleaned)
          raise DomainError.new(
            code: "invalid_reaction",
            message: "请选择有效的预设暖心反馈按钮"
          )
        end

        label = format_parent_label(student: student, binding: binding_record, user: actor)
        record_first_read_if_needed!(report: report, student: student, binding: binding_record, actor: actor)

        report.update!(
          parent_reaction: cleaned,
          parent_reacted_at: Time.current,
          parent_reacted_by_user: actor,
          parent_reacted_by_label: label
        )

        reloaded = report.reload
        {
          student: DailyReports::Serializers.student_brief(student),
          readonly_expired_notice: nil,
          report: DailyReports::Serializers.parent_report(
            reloaded,
            can_edit_next_day_note: can_edit_next_day_note?(student: student, report: reloaded)
          )
        }
      end

      def save_next_day_note!(access:, actor:, student_id:, report_id:, next_day_note:)
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        ensure_in_care!(
          student: student,
          message: "该学员当前未处于在托状态，历史每日学情日报仅支持只读浏览"
        )
        report = find_parent_sent_report!(student: student, report_id: report_id)

        unless latest_sent_report?(student: student, report: report)
          raise DomainError.new(
            code: "report_not_latest",
            message: "仅可在最新一期已发送日报中提交或修改明日叮嘱，以确保次日准确置顶"
          )
        end

        cleaned = next_day_note.to_s.strip
        if cleaned.length < 2 || cleaned.length > DailyReport::MAX_NEXT_DAY_NOTE_LENGTH
          raise DomainError.new(
            code: "invalid_next_day_note",
            message: "明日叮嘱需填写 2 至 #{DailyReport::MAX_NEXT_DAY_NOTE_LENGTH} 个字"
          )
        end

        Security::ContentModerationGuard.verify_text!(content: cleaned, user: actor)

        label = format_parent_label(student: student, binding: binding_record, user: actor)
        record_first_read_if_needed!(report: report, student: student, binding: binding_record, actor: actor)

        attrs = {
          next_day_note: cleaned,
          next_day_note_submitted_at: Time.current,
          next_day_note_by_user: actor,
          next_day_note_by_label: label
        }
        # If the parent updates an already-acknowledged note with new text, re-pin for tutor acknowledgement.
        if cleaned != report.next_day_note.to_s
          attrs[:next_day_note_acknowledged_at] = nil
          attrs[:next_day_note_acknowledged_by_user] = nil
        end
        report.update!(attrs)

        reloaded = report.reload
        {
          student: DailyReports::Serializers.student_brief(student),
          readonly_expired_notice: nil,
          report: DailyReports::Serializers.parent_report(
            reloaded,
            can_edit_next_day_note: true
          )
        }
      end

      def acknowledge_next_day_note!(access:, actor:, report_id:)
        report = DailyReport.includes(:student, :next_day_note_acknowledged_by_user).find(report_id)
        access.authorize_staff_student!(report.student)

        unless report.sent? && report.next_day_note.present?
          raise DomainError.new(
            code: "next_day_note_not_found",
            message: "该日报暂无可确认的明日叮嘱",
            http_status: :not_found
          )
        end

        now = Time.current
        DailyReport
          .where(id: report.id, status: DailyReport::STATUS_SENT, next_day_note_acknowledged_at: nil)
          .where.not(next_day_note: [ nil, "" ])
          .update_all(
            next_day_note_acknowledged_at: now,
            next_day_note_acknowledged_by_user_id: actor.id,
            updated_at: now
          )

        {
          pinned_next_day_note: DailyReports::Serializers.pinned_next_day_note(report.reload)
        }
      end

      private

      def load_and_authorize_staff_student!(access:, student_id:)
        student = Student.includes(:campus, :school_class, :care_group).find(student_id)
        access.authorize_staff_student!(student)
        student
      end

      def ensure_in_care!(student:, message: "该学员当前未处于在托状态，暂不可采集或发送新的每日学情日报")
        return if student.in_care_on?(today: Date.current)

        raise DomainError.new(
          code: "student_not_in_care",
          message: message
        )
      end

      def latest_sent_report?(student:, report:)
        !DailyReport.sent
          .where(student_id: student.id)
          .where("report_date > ?", report.report_date)
          .exists?
      end

      def can_edit_next_day_note?(student:, report:)
        student.in_care_on?(today: Date.current) && latest_sent_report?(student: student, report: report)
      end

      def ensure_not_sent!(report)
        return unless report.sent?

        raise DomainError.new(
          code: "report_already_sent",
          message: "该份每日学情日报已人工确认发送给家长，不可重复修改或重发"
        )
      end

      def find_parent_sent_report!(student:, report_id:)
        report = DailyReport.sent
          .includes(:sent_by_user, :campus, :next_day_note_acknowledged_by_user, daily_report_photos: :media_asset)
          .find_by(id: report_id, student_id: student.id)

        if report.nil?
          raise DomainError.new(
            code: "not_found",
            message: "未找到已发布的每日学情日报",
            http_status: :not_found
          )
        end

        report
      end

      def format_parent_label(student:, binding:, user:)
        relation = binding&.relation_label.to_s.strip
        return "#{student.nickname}#{relation}" if relation.present?

        Attendance::DailyState.user_name(user, fallback: "家长") || "家长"
      end

      def record_first_read_if_needed!(report:, student:, binding:, actor:)
        return if report.nil? || !report.sent? || report.parent_read?
        return unless student.in_care_on?(today: Date.current)

        now = Time.current
        label = format_parent_label(student: student, binding: binding, user: actor)
        DailyReport.where(id: report.id, status: DailyReport::STATUS_SENT, first_read_at: nil)
          .update_all(
            first_read_at: now,
            first_read_by_user_id: actor.id,
            first_read_by_label: label,
            updated_at: now
          )
        report.reload
      end

      def find_report(student:, report_date:)
        DailyReport.includes(
          :operator_user, :sent_by_user, :voice_media_asset,
          :next_day_note_acknowledged_by_user, daily_report_photos: :media_asset
        ).find_by(student_id: student.id, report_date: report_date)
      end

      def reload_report(report_id)
        DailyReport.includes(
          :operator_user, :sent_by_user, :voice_media_asset,
          :next_day_note_acknowledged_by_user, daily_report_photos: :media_asset
        ).find(report_id)
      end

      def find_or_create_editable_report!(student:, report_date:, actor:)
        report =
          begin
            ActiveRecord::Base.transaction(requires_new: true) do
              DailyReport.find_or_create_by!(student: student, report_date: report_date) do |record|
                record.campus_id = student.campus_id
                record.care_group_id = student.care_group_id
                record.grade_band = DailyReport.grade_band_for(student.grade)
                record.status = DailyReport::STATUS_COLLECTING
                record.operator_user = actor
              end
            end
          rescue ActiveRecord::RecordNotUnique
            DailyReport.find_by!(student: student, report_date: report_date)
          end

        ensure_not_sent!(report)
        report
      end

      def build_staff_payload(student:, report_date:, report:)
        hw_summary = Homework::StudentTaskManager.daily_summary(student: student, homework_date: report_date)
        attendance_record = AttendanceRecord.find_by(student_id: student.id, attendance_date: report_date)
        active_leave = LeaveRequest.active.find_by(student_id: student.id, attendance_date: report_date)
        daily_state = Attendance::DailyState.new(
          student: student,
          date: report_date,
          today: Date.current,
          attendance_record: attendance_record,
          active_leave: active_leave
        )

        {
          report_date: report_date.iso8601,
          student: DailyReports::Serializers.student_brief(student),
          attendance_summary: {
            status: daily_state.status,
            status_label: daily_state.status_label,
            arrived_time_label: Attendance::DailyState.format_time_label(attendance_record&.arrived_at),
            departed_time_label: Attendance::DailyState.format_time_label(attendance_record&.departed_at)
          },
          homework_summary: hw_summary,
          daily_report: DailyReports::Serializers.staff_report(
            report: report,
            student: student,
            report_date: report_date
          ),
          share_card: report&.sent? ? DailyReports::Serializers.share_card(student: student, report: report) : nil
        }
      end

      def cast_bool(val)
        ActiveModel::Type::Boolean.new.cast(val) == true
      end
    end
  end
end
