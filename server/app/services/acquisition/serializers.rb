module Acquisition
  # JSON serializers for Guest experience landing/diagnosis cards and Manager prospective leads feed.
  # Strictly prevents legal student names or full school-class names from leaking to public/guest views.
  module Serializers
    module_function

    def referrer_banner_from_resolved(resolved)
      return nil if resolved.nil?

      {
        referral_code: resolved[:referral_code],
        parent_user_id: resolved[:parent_user].id,
        student_id: resolved[:student].id,
        student_nickname: resolved[:student].nickname,
        relation_label: resolved[:relation_label],
        campus_id: resolved[:campus]&.id,
        campus_name: resolved[:campus]&.name,
        referrer_display_name: resolved[:referrer_display_name],
        endorsement_label: resolved[:endorsement_label]
      }
    end

    def referrer_banner_from_lead(lead)
      return nil unless lead&.referred?

      student = lead.referrer_student
      campus = lead.referrer_campus || student&.campus
      relation = lead.referrer_relation_label.presence || "家长"
      nickname = student&.nickname.presence || "同班学员"
      display_label = "#{nickname}#{relation}"

      {
        referral_code: lead.referral_code.presence || (student ? ReferralResolver.encode(parent_user_id: lead.referrer_parent_user_id, student_id: student.id) : nil),
        parent_user_id: lead.referrer_parent_user_id,
        student_id: lead.referrer_student_id,
        student_nickname: nickname,
        relation_label: relation,
        campus_id: campus&.id,
        campus_name: campus&.name,
        referrer_display_name: display_label,
        endorsement_label: "同班家长推荐 · #{display_label}邀您体验"
      }
    end

    def manager_referrer(lead)
      return nil unless lead&.referred?

      parent = lead.referrer_parent_user
      student = lead.referrer_student
      campus = lead.referrer_campus || student&.campus
      relation = lead.referrer_relation_label.presence || "家长"
      parent_name = Display::Formatting.user_name(parent, fallback: "#{student&.nickname}#{relation}")

      {
        parent_user_id: lead.referrer_parent_user_id,
        parent_name: parent_name,
        relation_label: relation,
        student_id: lead.referrer_student_id,
        student_nickname: student&.nickname,
        campus_id: campus&.id,
        campus_name: campus&.name,
        display_label: student ? "#{parent_name}（#{student.nickname}#{relation}）" : parent_name
      }
    end

    def guest_diagnosis(diagnosis)
      {
        id: diagnosis.id,
        status: diagnosis.status,
        status_label: diagnosis.status_label,
        child_grade: diagnosis.child_grade,
        subject: diagnosis.subject,
        weak_knowledge_points: Array(diagnosis.weak_knowledge_points),
        mistake_summary: diagnosis.mistake_summary,
        cause_analysis: diagnosis.cause_analysis,
        home_guidance: diagnosis.home_guidance,
        error_code: diagnosis.error_code,
        error_message: diagnosis.error_message,
        source_photo: diagnosis.media_asset&.signed_payload,
        created_at: diagnosis.created_at&.iso8601,
        completed_at: diagnosis.completed_at&.iso8601,
        time_label: format_datetime(diagnosis.completed_at || diagnosis.created_at)
      }
    end

    def guest_lead_for_guest(lead)
      {
        id: lead.id,
        phone_number: lead.phone_number,
        masked_phone: lead.masked_phone,
        diagnosis_used_count: lead.diagnosis_used_count,
        diagnosis_quota_limit: lead.diagnosis_quota_limit,
        remaining_quota: lead.remaining_quota,
        quota_exhausted: lead.quota_exhausted?,
        referrer: referrer_banner_from_lead(lead)
      }
    end

    def guest_lead_for_manager(lead)
      diagnoses = lead.guest_diagnoses.sort_by { |d| [ d.created_at || Time.at(0), d.id ] }.reverse.first(5)

      {
        id: lead.id,
        phone_number: lead.phone_number,
        masked_phone: lead.masked_phone,
        authorized_at: lead.authorized_at&.iso8601,
        authorized_time_label: format_datetime(lead.authorized_at),
        diagnosis_used_count: lead.diagnosis_used_count,
        diagnosis_quota_limit: lead.diagnosis_quota_limit,
        remaining_quota: lead.remaining_quota,
        quota_exhausted: lead.quota_exhausted?,
        latest_grade: lead.latest_grade,
        latest_subject: lead.latest_subject,
        latest_weak_points_summary: lead.latest_weak_points_summary,
        last_diagnosed_at: lead.last_diagnosed_at&.iso8601,
        last_diagnosed_time_label: format_datetime(lead.last_diagnosed_at),
        referral_source_label: lead.referred? ? "老家长推荐" : "自然到访",
        referrer: manager_referrer(lead),
        recent_diagnoses: diagnoses.map { |d| guest_diagnosis(d) }
      }
    end

    def format_datetime(timestamp)
      return "" if timestamp.nil?

      timestamp.in_time_zone(Display::Formatting::TIME_ZONE).strftime("%m-%d %H:%M")
    end
  end
end
