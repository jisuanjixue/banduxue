module Acquisition
  # JSON serializers for Guest experience landing/diagnosis cards and Manager prospective leads feed.
  # Strictly prevents legal student names or full school-class names from leaking to public/guest views.
  module Serializers
    module_function

    def referrer_banner_from_resolved(resolved)
      return nil if resolved.nil?

      {
        referral_code: resolved[:referral_code],
        student_nickname: resolved[:student].nickname,
        relation_label: resolved[:relation_label],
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
      display_label = Acquisition::LeadAttribution.display_label(nickname: nickname, relation_label: relation)

      {
        referral_code: lead.referral_code.presence || (student ? Acquisition::LeadAttribution.encode(parent_user_id: lead.referrer_parent_user_id, student_id: student.id) : nil),
        student_nickname: nickname,
        relation_label: relation,
        campus_name: campus&.name,
        referrer_display_name: display_label,
        endorsement_label: Acquisition::LeadAttribution.endorsement_label(display_label)
      }
    end

    def manager_referrer(lead)
      return nil unless lead&.referred?

      parent = lead.referrer_parent_user
      student = lead.referrer_student
      campus = lead.referrer_campus || student&.campus
      relation = lead.referrer_relation_label.presence || "家长"
      student_relation_label = student ? "#{student.nickname}#{relation}" : relation
      parent_name = Display::Formatting.user_name(parent, fallback: student_relation_label)
      display_label =
        if student.nil? || parent_name == student_relation_label
          parent_name
        else
          "#{parent_name}（#{student_relation_label}）"
        end

      {
        parent_user_id: lead.referrer_parent_user_id,
        parent_name: parent_name,
        relation_label: relation,
        student_id: lead.referrer_student_id,
        student_nickname: student&.nickname,
        campus_id: campus&.id,
        campus_name: campus&.name,
        display_label: display_label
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

    def open_campus(campus)
      {
        id: campus.id,
        name: campus.name,
        address: campus.address,
        contact_phone: campus.contact_phone
      }
    end

    def trial_pass_for_guest(pass)
      {
        id: pass.id,
        code: pass.code,
        status: pass.status,
        status_label: pass.status_label,
        child_nickname: pass.child_nickname,
        school_name: pass.school_name,
        grade: pass.grade,
        grade_label: "#{pass.grade}年级",
        campus_id: pass.campus_id,
        campus_name: pass.campus&.name,
        campus_address: pass.campus&.address,
        campus_contact_phone: pass.campus&.contact_phone,
        planned_visit_date: pass.planned_visit_date&.iso8601,
        masked_phone: pass.masked_phone,
        referrer: referrer_banner_from_lead(pass),
        redeemed_at: pass.redeemed_at&.iso8601,
        converted_at: pass.converted_at&.iso8601,
        created_at: pass.created_at&.iso8601,
        created_time_label: format_datetime(pass.created_at)
      }
    end

    def trial_pass_for_manager(pass)
      {
        id: pass.id,
        code: pass.code,
        status: pass.status,
        status_label: pass.status_label,
        phone_number: pass.phone_number,
        masked_phone: pass.masked_phone,
        child_nickname: pass.child_nickname,
        school_name: pass.school_name,
        grade: pass.grade,
        grade_label: "#{pass.grade}年级",
        campus_id: pass.campus_id,
        campus_name: pass.campus&.name,
        planned_visit_date: pass.planned_visit_date&.iso8601,
        referral_source_label: pass.referred? ? "老家长推荐" : "自然到访",
        referrer: manager_referrer(pass),
        redeemed_at: pass.redeemed_at&.iso8601,
        redeemed_time_label: format_datetime(pass.redeemed_at),
        redeemed_by_name: pass.redeemed_by_user ? Display::Formatting.user_name(pass.redeemed_by_user, fallback: "管理员") : nil,
        converted_at: pass.converted_at&.iso8601,
        converted_time_label: format_datetime(pass.converted_at),
        converted_by_name: pass.converted_by_user ? Display::Formatting.user_name(pass.converted_by_user, fallback: "管理员") : nil,
        reward_extend_days: pass.reward_extend_days,
        reward_habit_points: pass.reward_habit_points,
        reward_note: pass.reward_note,
        reward_student_expires_on_after: pass.reward_student_expires_on_after&.iso8601,
        created_at: pass.created_at&.iso8601,
        created_time_label: format_datetime(pass.created_at)
      }
    end

    def trial_pass_for_parent(pass)
      progress_step =
        case pass.status
        when TrialPass::STATUS_CONVERTED then 3
        when TrialPass::STATUS_REDEEMED then 2
        else 1
        end

      # Strictly mask prospective parent's phone number on Parent views (middle 4 digits hidden).
      {
        id: pass.id,
        code: pass.code,
        status: pass.status,
        status_label: pass.status_label,
        progress_step: progress_step,
        child_nickname: pass.child_nickname,
        school_name: pass.school_name,
        grade: pass.grade,
        grade_label: "#{pass.grade}年级",
        campus_name: pass.campus&.name,
        masked_phone: pass.masked_phone,
        planned_visit_date: pass.planned_visit_date&.iso8601,
        redeemed_time_label: format_datetime(pass.redeemed_at),
        converted_time_label: format_datetime(pass.converted_at),
        reward_extend_days: pass.reward_extend_days,
        reward_habit_points: pass.reward_habit_points,
        reward_note: pass.reward_note,
        reward_student_expires_on_after: pass.reward_student_expires_on_after&.iso8601,
        created_time_label: format_datetime(pass.created_at)
      }
    end

    def parent_referral_share_card(parent_user:, student:, binding_record:)
      code = Acquisition::LeadAttribution.encode(parent_user_id: parent_user.id, student_id: student.id)
      display_label = Acquisition::LeadAttribution.display_label(
        nickname: student.nickname,
        relation_label: binding_record.relation_label
      )
      share_path = Notifications::WechatNotifier.workspace_path(referral_code: code, leading_slash: true)

      {
        referral_code: code,
        referrer_display_name: display_label,
        share_title: "#{display_label}邀您免费领取伴读学晚托《试托体验卡》+ 2 次 AI 错题诊断",
        share_subtitle: "推荐校区：#{student.campus&.name || '伴读学晚托校区'} · 好朋友到店报名后可获托管顺延或习惯积分奖励",
        share_path: share_path,
        button_text: "一键转发微信邀请卡片",
        dev_preview_path: share_path
      }
    end

    def format_datetime(timestamp)
      return "" if timestamp.nil?

      timestamp.in_time_zone(Display::Formatting::TIME_ZONE).strftime("%m-%d %H:%M")
    end
  end
end
