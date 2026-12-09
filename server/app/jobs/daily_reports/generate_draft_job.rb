module DailyReports
  # Background Solid Queue job that transcribes tutor voice notes (if attached) and
  # composes a grade-band DailyReport draft via AiGateway (15s hard timeout).
  #
  # Hard invariant: NEVER transitions a report to `sent` and NEVER triggers parent notifications.
  # On 15s timeout or AI error, transitions cleanly to `ai_fallback` so tutors can retry or
  # apply the grade-band standard template immediately.
  class GenerateDraftJob < ApplicationJob
    queue_as :default

    def perform(daily_report_id:)
      report = DailyReport.includes(:student, :campus, :care_group, :voice_media_asset).find_by(id: daily_report_id)
      return if report.nil? || report.sent?

      student = report.student
      homework_summary = Homework::StudentTaskManager.daily_summary(
        student: student,
        homework_date: report.report_date
      )
      attendance_record = AttendanceRecord.find_by(
        student_id: student.id,
        attendance_date: report.report_date
      )

      transcript = transcribe_voice_if_present(report: report, student: student)

      if transcript.present?
        Security::ContentModerationGuard.verify_text!(content: transcript, user: report.operator_user)
      end

      prompt = DailyReports::GradeBandTemplates.build_ai_prompt(
        report: report,
        student: student,
        homework_summary: homework_summary,
        attendance_record: attendance_record,
        voice_transcript: transcript,
        tutor_notes: report.tutor_notes
      )

      ai_result = AiGateway.compose_educational_content(
        task: :daily_report,
        prompt: prompt,
        context: {
          student_nickname: student.nickname,
          grade: student.grade,
          grade_band: report.grade_band,
          total_duration_minutes: homework_summary[:total_duration_minutes],
          completed_count: homework_summary[:completed_count],
          total_count: homework_summary[:total_count]
        },
        response_format: :json
      )

      data = ai_result[:data].is_a?(Hash) ? ai_result[:data] : {}
      highlight = (data[:highlight] || data["highlight"]).to_s.strip
      detail = (data[:detail] || data["detail"]).to_s.strip
      advice = (data[:advice] || data["advice"]).to_s.strip

      if highlight.empty? || detail.empty?
        raise AiGateway::InvalidResponseError, "AI 生成日报结构不完整"
      end

      Security::ContentModerationGuard.verify_texts!(
        values: [ highlight, detail, advice ],
        user: report.operator_user
      )

      report.update!(
        status: DailyReport::STATUS_READY_FOR_REVIEW,
        voice_transcript: transcript.presence || report.voice_transcript,
        ai_highlight: highlight.slice(0, 1000),
        ai_detail: detail.slice(0, 1500),
        ai_advice: advice.presence&.slice(0, 1000) || "回家后请多肯定孩子的坚持与进步，早点休息。",
        ai_fallback_reason: nil,
        ai_fallback_message: nil,
        used_standard_template: false,
        homework_summary_snapshot: homework_summary
      )
    rescue AiGateway::TimeoutError
      mark_fallback!(
        report: report,
        homework_summary: homework_summary,
        reason: "timeout",
        message: "AI 生成日报超过 #{AiGateway.timeout_seconds} 秒超时，已自动进入降级待手动确认，可点击“重试 AI 生成”或“填入本学段标准评语模板”。"
      )
    rescue Security::ContentModerationGuard::RejectedError => e
      mark_fallback!(
        report: report,
        homework_summary: homework_summary,
        reason: "content_safety",
        message: "#{e.message}，请改为手动微调评语或填入标准模板后发送。"
      )
    rescue AiGateway::Error, StandardError => e
      Rails.logger.warn("[DailyReports::GenerateDraftJob] daily_report_id=#{daily_report_id} fallback: #{e.message}")
      mark_fallback!(
        report: report,
        homework_summary: homework_summary,
        reason: "error",
        message: "AI 服务暂时不可用，已切换降级待手动确认，可重试 AI 或一键填入本学段标准评语模板。"
      )
    end

    private

    def transcribe_voice_if_present(report:, student:)
      asset = report.voice_media_asset
      return nil unless asset&.file&.attached?

      audio_bytes = asset.file.download
      result = AiGateway.transcribe_voice(
        audio_bytes: audio_bytes,
        filename: asset.file.filename.to_s,
        content_type: asset.file.content_type.presence || "audio/mpeg",
        context: { student_nickname: student.nickname, grade: student.grade }
      )
      result[:text].to_s.strip
    end

    def mark_fallback!(report:, homework_summary:, reason:, message:)
      return if report.nil? || report.sent?

      report.update!(
        status: DailyReport::STATUS_AI_FALLBACK,
        ai_fallback_reason: reason,
        ai_fallback_message: message.to_s.slice(0, 200),
        homework_summary_snapshot: homework_summary || report.homework_summary_snapshot
      )
    end
  end
end
