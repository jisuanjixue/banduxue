module DailyReports
  # Dedicated JSON serializer separating Staff workspace views (which include raw voice,
  # tutor notes, and draft state) from Parent views (which strictly expose only sent,
  # teacher-confirmed content and signed photo URLs).
  module Serializers
    module_function

    def staff_report(report:, student:, report_date:)
      band = report ? report.grade_band : DailyReport.grade_band_for(student.grade)
      status = report ? report.status : DailyReport::STATUS_COLLECTING
      voice_url =
        if report&.voice_media_asset&.file&.attached?
          report.voice_media_asset.issue_signed_url[:signed_url]
        end

      {
        id: report&.id,
        student_id: student.id,
        report_date: report_date.iso8601,
        grade_band: band,
        grade_band_label: DailyReport.grade_band_label(band),
        status: status,
        status_label: DailyReport.status_label_for(status),
        parent_visible: report&.sent? || false,
        voice_media_asset_id: report&.voice_media_asset_id,
        voice_signed_url: voice_url,
        voice_transcript: report&.voice_transcript,
        tutor_notes: report&.tutor_notes.to_s,
        ai_highlight: report&.ai_highlight.to_s,
        ai_detail: report&.ai_detail.to_s,
        ai_advice: report&.ai_advice.to_s,
        ai_fallback_reason: report&.ai_fallback_reason,
        ai_fallback_message: report&.ai_fallback_message,
        used_standard_template: report&.used_standard_template || false,
        homework_summary_snapshot: report&.homework_summary_snapshot || {},
        photos: report ? report.daily_report_photos.map { |p| photo(p, include_extraction: true) } : [],
        extracted_mistakes: report ? report.mistake_records.sort_by(&:id).map { |m| Mistakes::Serializers.mistake(m) } : [],
        selected_habit_rule_ids: report ? Array(report.selected_habit_rule_ids).map(&:to_i) : [],
        awarded_habit_points: report&.habit_point_ledger&.points_delta.to_i,
        awarded_habit_rules: Array(report&.habit_point_ledger&.awarded_rules_snapshot),
        max_photos: DailyReport::MAX_PHOTOS,
        sent_by_name: Display::Formatting.user_name(report&.sent_by_user, fallback: "辅导老师"),
        sent_at: report&.sent_at&.iso8601
      }.merge(parent_feedback_fields(report))
    end

    # Parent serializer: strictly excludes raw voice audio, raw voice_transcript, and raw tutor_notes.
    def parent_report(report, can_edit_next_day_note: false)
      {
        id: report.id,
        student_id: report.student_id,
        report_date: report.report_date.iso8601,
        grade_band: report.grade_band,
        grade_band_label: report.grade_band_label,
        status: report.status,
        status_label: report.status_label,
        parent_visible: true,
        can_edit_next_day_note: can_edit_next_day_note,
        ai_highlight: report.ai_highlight.to_s,
        ai_detail: report.ai_detail.to_s,
        ai_advice: report.ai_advice.to_s,
        homework_summary_snapshot: report.homework_summary_snapshot || {},
        photos: report.daily_report_photos.map { |p| photo(p) },
        awarded_habit_points: report.habit_point_ledger&.points_delta.to_i,
        awarded_habit_rules: Array(report.habit_point_ledger&.awarded_rules_snapshot),
        sent_by_name: Display::Formatting.user_name(report.sent_by_user, fallback: "辅导老师"),
        sent_at: report.sent_at&.iso8601
      }.merge(parent_feedback_fields(report))
    end

    def parent_feedback_fields(report)
      {
        parent_read: report&.parent_read? || false,
        first_read_at: report&.first_read_at&.iso8601,
        first_read_time_label: Display::Formatting.time_hhmm(report&.first_read_at),
        first_read_by_label: report&.first_read_by_label,
        parent_reaction: report&.parent_reaction,
        parent_reacted_at: report&.parent_reacted_at&.iso8601,
        parent_reacted_by_label: report&.parent_reacted_by_label,
        reaction_presets: DailyReport::PARENT_REACTIONS,
        next_day_note: report&.next_day_note.to_s,
        next_day_note_by_label: report&.next_day_note_by_label,
        next_day_note_submitted_at: report&.next_day_note_submitted_at&.iso8601,
        next_day_note_acknowledged: report&.next_day_note_acknowledged? || false,
        next_day_note_acknowledged_at: report&.next_day_note_acknowledged_at&.iso8601,
        next_day_note_acknowledged_by_name: Display::Formatting.user_name(
          report&.next_day_note_acknowledged_by_user,
          fallback: "辅导老师"
        )
      }
    end

    def pinned_next_day_note(report)
      return nil if report.nil? || report.next_day_note.blank?

      {
        daily_report_id: report.id,
        source_report_date: report.report_date.iso8601,
        content: report.next_day_note,
        submitted_by_label: report.next_day_note_by_label.presence || "家长",
        submitted_at: report.next_day_note_submitted_at&.iso8601,
        acknowledged: report.next_day_note_acknowledged?,
        acknowledged_at: report.next_day_note_acknowledged_at&.iso8601,
        acknowledged_by_name: Display::Formatting.user_name(
          report.next_day_note_acknowledged_by_user,
          fallback: "辅导老师"
        )
      }
    end

    def report_summary(report)
      {
        id: report.id,
        report_date: report.report_date.iso8601,
        grade_band: report.grade_band,
        grade_band_label: report.grade_band_label,
        ai_highlight: report.ai_highlight.to_s,
        photo_count: report.daily_report_photos.size,
        sent_at: report.sent_at&.iso8601,
        sent_by_name: Display::Formatting.user_name(report.sent_by_user, fallback: "辅导老师")
      }
    end

    def photo(photo_record, include_extraction: false)
      asset = photo_record.media_asset
      signed = asset&.file&.attached? ? asset.issue_signed_url : nil
      payload = {
        id: photo_record.id,
        media_asset_id: photo_record.media_asset_id,
        is_handwriting_sample: photo_record.is_handwriting_sample,
        contains_mistake: photo_record.contains_mistake,
        position: photo_record.position,
        storage_public: ActiveStorage::Blob.service.public?,
        signed_url: signed&.dig(:signed_url),
        expires_in_seconds: signed&.dig(:expires_in_seconds),
        expires_at: signed&.dig(:expires_at)
      }
      if include_extraction
        payload[:mistake_extraction] = Mistakes::Serializers.extraction(photo_record.mistake_extraction, include_photo: false)
      end
      payload
    end

    def student_brief(student)
      Students::Serializer.brief(student, today: Date.current, include_contact_phone: true)
    end

    def expired_readonly_notice(student)
      return nil unless student.effective_lifecycle_status(today: Date.current) == Student::EXPIRED

      {
        title: "温情留存只读模式",
        message: "#{student.nickname}的托管周期已于 #{student.care_expires_on.iso8601} 结束。您仍可随时回看全部历史每日学情日报与成长档案，如需续期恢复每日记录，请联系#{student.campus.name}（#{student.campus.contact_phone}）。",
        campus_name: student.campus.name,
        contact_phone: student.campus.contact_phone,
        care_expires_on: student.care_expires_on.iso8601
      }
    end

    def share_card(student:, report:)
      {
        title: "【每日学情日报】#{student.nickname} #{report.report_date.iso8601} 晚托学习与习惯反馈",
        summary: report.ai_highlight.to_s.slice(0, 60),
        path: Notifications::ParentNotifier.workspace_path(
          tab: "daily",
          student_id: student.id,
          date: report.report_date,
          leading_slash: true
        )
      }
    end
  end
end
