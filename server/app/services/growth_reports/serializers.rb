module GrowthReports
  # JSON serializers for GrowthReport staff review & parent read-only views,
  # issuing 15-minute private signed URLs for Handwriting Samples.
  module Serializers
    module_function

    def handwriting_sample(photo_record)
      return nil if photo_record.nil?

      asset = photo_record.media_asset
      signed = asset&.file&.attached? ? asset.issue_signed_url : nil
      {
        photo_id: photo_record.id,
        media_asset_id: photo_record.media_asset_id,
        daily_report_id: photo_record.daily_report_id,
        report_date: photo_record.daily_report&.report_date&.iso8601,
        storage_public: ActiveStorage::Blob.service.public?,
        signed_url: signed&.dig(:signed_url),
        expires_in_seconds: signed&.dig(:expires_in_seconds),
        expires_at: signed&.dig(:expires_at)
      }
    end

    def handwriting_slot(photo_id:, asset:, sample_date:)
      return nil if asset.nil? && photo_id.nil?

      signed = asset&.file&.attached? ? asset.issue_signed_url : nil
      {
        photo_id: photo_id,
        media_asset_id: asset&.id,
        report_date: sample_date&.iso8601,
        storage_public: ActiveStorage::Blob.service.public?,
        signed_url: signed&.dig(:signed_url),
        expires_in_seconds: signed&.dig(:expires_in_seconds),
        expires_at: signed&.dig(:expires_at)
      }
    end

    def growth_report(report)
      {
        id: report.id,
        student_id: report.student_id,
        campus_id: report.campus_id,
        period_type: report.period_type,
        period_label: report.period_label,
        period_start_on: report.period_start_on.iso8601,
        period_end_on: report.period_end_on.iso8601,
        status: report.status,
        status_label: report.status_label,
        parent_visible: report.sent?,
        title: report.title,
        stats_snapshot: report.stats_snapshot || {},
        early_handwriting: handwriting_slot(
          photo_id: report.early_handwriting_photo_id,
          asset: report.early_handwriting_media_asset,
          sample_date: report.early_handwriting_date
        ),
        latest_handwriting: handwriting_slot(
          photo_id: report.latest_handwriting_photo_id,
          asset: report.latest_handwriting_media_asset,
          sample_date: report.latest_handwriting_date
        ),
        ai_summary: report.ai_summary.to_s,
        ai_advice: report.ai_advice.to_s,
        ai_fallback_reason: report.ai_fallback_reason,
        ai_fallback_message: report.ai_fallback_message,
        used_standard_template: report.used_standard_template,
        sent_by_name: report.sent_by_user ? Display::Formatting.user_name(report.sent_by_user, fallback: "辅导老师") : nil,
        sent_at: report.sent_at&.iso8601,
        created_at: report.created_at&.iso8601,
        updated_at: report.updated_at&.iso8601
      }
    end

    def expired_readonly_notice(student)
      return nil unless student.effective_lifecycle_status(today: Date.current) == Student::EXPIRED

      {
        title: "温情留存只读模式",
        message: "#{student.nickname}的托管周期已于 #{student.care_expires_on.iso8601} 结束。您仍可随时翻阅过往全部周度/月度成长报告与书写对比档案，如需续期恢复每日记录，请联系#{student.campus.name}（#{student.campus.contact_phone}）。",
        campus_name: student.campus.name,
        contact_phone: student.campus.contact_phone,
        care_expires_on: student.care_expires_on.iso8601
      }
    end
  end
end
