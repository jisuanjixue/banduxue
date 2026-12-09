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
            ai_advice: final_advice.presence || "回家后请多肯定孩子的认真与进步，早点休息。",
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
        build_staff_payload(student: student, report_date: report_date, report: reloaded).merge(
          share_card: build_share_card(student: student, report: reloaded)
        )
      end

      def parent_index(access:, student_id:, date: nil)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        target_date = date.present? ? Input::IsoDate.parse!(date, message: "日报日期格式无效，请使用 YYYY-MM-DD 格式") : nil

        sent_scope = DailyReport.sent
          .includes(:sent_by_user, :campus, daily_report_photos: :media_asset)
          .where(student_id: student.id)
          .recent_first

        selected_report =
          if target_date.present?
            sent_scope.find_by(report_date: target_date)
          else
            sent_scope.first
          end

        recent_reports = sent_scope.limit(30).to_a

        {
          student: serialize_student_brief(student),
          requested_date: target_date&.iso8601,
          readonly_expired_notice: build_expired_readonly_notice(student),
          report: selected_report ? serialize_report(selected_report, include_signed_urls: true) : nil,
          recent_reports: recent_reports.map { |r| serialize_report_summary(r) }
        }
      end

      def parent_show(access:, student_id:, report_id:)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        report = DailyReport.sent
          .includes(:sent_by_user, :campus, daily_report_photos: :media_asset)
          .find_by(id: report_id, student_id: student.id)

        if report.nil?
          raise DomainError.new(
            code: "not_found",
            message: "未找到已发布的每日学情日报",
            http_status: :not_found
          )
        end

        {
          student: serialize_student_brief(student),
          readonly_expired_notice: build_expired_readonly_notice(student),
          report: serialize_report(report, include_signed_urls: true)
        }
      end

      private

      def load_and_authorize_staff_student!(access:, student_id:)
        student = Student.includes(:campus, :school_class, :care_group).find(student_id)
        access.authorize_staff_student!(student)
        student
      end

      def ensure_in_care!(student:)
        return if student.in_care_on?(today: Date.current)

        raise DomainError.new(
          code: "student_not_in_care",
          message: "该学员当前未处于在托状态，暂不可采集或发送新的每日学情日报"
        )
      end

      def ensure_not_sent!(report)
        return unless report.sent?

        raise DomainError.new(
          code: "report_already_sent",
          message: "该份每日学情日报已人工确认发送给家长，不可重复修改或重发"
        )
      end

      def find_report(student:, report_date:)
        DailyReport.includes(:operator_user, :sent_by_user, :voice_media_asset, daily_report_photos: :media_asset)
          .find_by(student_id: student.id, report_date: report_date)
      end

      def reload_report(report_id)
        DailyReport.includes(:operator_user, :sent_by_user, :voice_media_asset, daily_report_photos: :media_asset)
          .find(report_id)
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
          student: serialize_student_brief(student),
          attendance_summary: {
            status: daily_state.status,
            status_label: daily_state.status_label,
            arrived_time_label: Attendance::DailyState.format_time_label(attendance_record&.arrived_at),
            departed_time_label: Attendance::DailyState.format_time_label(attendance_record&.departed_at)
          },
          homework_summary: hw_summary,
          daily_report: report ? serialize_report(report, include_signed_urls: true) : serialize_empty_shell(student: student, report_date: report_date),
          standard_template_preview: DailyReports::GradeBandTemplates.standard_template(
            student: student,
            homework_summary: hw_summary,
            attendance_record: attendance_record
          ),
          share_card: report&.sent? ? build_share_card(student: student, report: report) : nil
        }
      end

      def serialize_empty_shell(student:, report_date:)
        band = DailyReport.grade_band_for(student.grade)
        {
          id: nil,
          student_id: student.id,
          report_date: report_date.iso8601,
          grade_band: band,
          grade_band_label: DailyReport.grade_band_label(band),
          status: DailyReport::STATUS_COLLECTING,
          status_label: DailyReport.status_label_for(DailyReport::STATUS_COLLECTING),
          parent_visible: false,
          voice_media_asset_id: nil,
          voice_signed_url: nil,
          voice_transcript: nil,
          tutor_notes: "",
          ai_highlight: "",
          ai_detail: "",
          ai_advice: "",
          ai_fallback_reason: nil,
          ai_fallback_message: nil,
          used_standard_template: false,
          homework_summary_snapshot: {},
          photos: [],
          max_photos: DailyReport::MAX_PHOTOS,
          sent_by_name: nil,
          sent_at: nil
        }
      end

      def serialize_report(report, include_signed_urls:)
        voice_url = nil
        if include_signed_urls && report.voice_media_asset&.file&.attached?
          voice_url = report.voice_media_asset.issue_signed_url[:signed_url]
        end

        {
          id: report.id,
          student_id: report.student_id,
          report_date: report.report_date.iso8601,
          grade_band: report.grade_band,
          grade_band_label: report.grade_band_label,
          status: report.status,
          status_label: report.status_label,
          parent_visible: report.sent?,
          voice_media_asset_id: report.voice_media_asset_id,
          voice_signed_url: voice_url,
          voice_transcript: report.voice_transcript,
          tutor_notes: report.tutor_notes.to_s,
          ai_highlight: report.ai_highlight.to_s,
          ai_detail: report.ai_detail.to_s,
          ai_advice: report.ai_advice.to_s,
          ai_fallback_reason: report.ai_fallback_reason,
          ai_fallback_message: report.ai_fallback_message,
          used_standard_template: report.used_standard_template,
          homework_summary_snapshot: report.homework_summary_snapshot,
          photos: report.daily_report_photos.map { |p| serialize_photo(p, include_signed_urls: include_signed_urls) },
          max_photos: DailyReport::MAX_PHOTOS,
          sent_by_name: Attendance::DailyState.user_name(report.sent_by_user, fallback: "辅导老师"),
          sent_at: report.sent_at&.iso8601
        }
      end

      def serialize_report_summary(report)
        {
          id: report.id,
          report_date: report.report_date.iso8601,
          grade_band: report.grade_band,
          grade_band_label: report.grade_band_label,
          ai_highlight: report.ai_highlight.to_s,
          photo_count: report.daily_report_photos.size,
          sent_at: report.sent_at&.iso8601,
          sent_by_name: Attendance::DailyState.user_name(report.sent_by_user, fallback: "辅导老师")
        }
      end

      def serialize_photo(photo, include_signed_urls:)
        asset = photo.media_asset
        signed = include_signed_urls && asset&.file&.attached? ? asset.issue_signed_url : nil
        {
          id: photo.id,
          media_asset_id: photo.media_asset_id,
          is_handwriting_sample: photo.is_handwriting_sample,
          contains_mistake: photo.contains_mistake,
          position: photo.position,
          storage_public: ActiveStorage::Blob.service.public?,
          signed_url: signed&.dig(:signed_url),
          expires_in_seconds: signed&.dig(:expires_in_seconds),
          expires_at: signed&.dig(:expires_at)
        }
      end

      def serialize_student_brief(student)
        today = Date.current
        {
          id: student.id,
          full_name: student.full_name,
          nickname: student.nickname,
          grade: student.grade,
          campus_id: student.campus_id,
          campus_name: student.campus.name,
          campus_contact_phone: student.campus.contact_phone,
          school_class_name: student.school_class.full_name,
          care_group_name: student.care_group.name,
          lifecycle_status: student.effective_lifecycle_status(today: today),
          lifecycle_label: student.lifecycle_label(today: today),
          care_expires_on: student.care_expires_on.iso8601
        }
      end

      def build_expired_readonly_notice(student)
        return nil unless student.effective_lifecycle_status(today: Date.current) == Student::EXPIRED

        {
          title: "温情留存只读模式",
          message: "#{student.nickname}的托管周期已于 #{student.care_expires_on.iso8601} 结束。您仍可随时回看全部历史每日学情日报与成长档案，如需续期恢复每日记录，请联系#{student.campus.name}（#{student.campus.contact_phone}）。",
          campus_name: student.campus.name,
          contact_phone: student.campus.contact_phone,
          care_expires_on: student.care_expires_on.iso8601
        }
      end

      def build_share_card(student:, report:)
        {
          title: "【每日学情日报】#{student.nickname} #{report.report_date.iso8601} 晚托学习与习惯反馈",
          summary: report.ai_highlight.to_s.slice(0, 60),
          path: "/pages/workspace/index?tab=daily&student_id=#{student.id}&date=#{report.report_date.iso8601}"
        }
      end

      def cast_bool(val)
        ActiveModel::Type::Boolean.new.cast(val) == true
      end
    end
  end
end
