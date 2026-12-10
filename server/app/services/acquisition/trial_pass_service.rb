module Acquisition
  # Deep domain module owning the TrialPass lifecycle:
  # - Guest electronic TrialPass claim with locked referral attribution & duplicate active-pass guard
  # - Real-time Manager WeChat template notification on new bookings
  # - Manager in-store redemption (by ID or verification code) and conversion reward ledger
  # - Parent referral share card generation & masked-phone progress tracker
  class TrialPassService
    MAX_ADVANCE_BOOKING_DAYS = 60

    class << self
      def open_campuses_payload(preferred_campus_id: nil)
        campuses = Campus.where(status: "open").ordered.to_a
        default_id =
          if preferred_campus_id.present? && campuses.any? { |c| c.id == preferred_campus_id.to_i }
            preferred_campus_id.to_i
          else
            campuses.first&.id
          end

        {
          campuses: campuses.map { |c| Acquisition::Serializers.open_campus(c) },
          default_campus_id: default_id
        }
      end

      def guest_index(user:)
        lead = Acquisition::GuestDiagnosisService.record_guest_authorization!(user: user)
        passes = TrialPass.with_associations.where(guest_lead_id: lead.id).recent_first.to_a
        campus_info = open_campuses_payload(preferred_campus_id: lead.referrer_campus_id)

        {
          lead: Acquisition::Serializers.guest_lead_for_guest(GuestLead.with_associations.find(lead.id)),
          campuses: campus_info[:campuses],
          default_campus_id: campus_info[:default_campus_id],
          trial_passes: passes.map { |p| Acquisition::Serializers.trial_pass_for_guest(p) }
        }
      end

      def claim!(
        user:,
        child_nickname:,
        school_name:,
        grade:,
        campus_id:,
        planned_visit_date:,
        referral_code: nil,
        scene: nil,
        referrer_parent_id: nil,
        referrer_student_id: nil
      )
        lead = Acquisition::GuestDiagnosisService.record_guest_authorization!(
          user: user,
          referral_code: referral_code,
          scene: scene,
          referrer_parent_id: referrer_parent_id,
          referrer_student_id: referrer_student_id
        )

        cleaned_nickname = validate_text_field!(
          child_nickname,
          max_length: 20,
          code: "invalid_child_nickname",
          message: "请填写孩子小名/昵称（1 至 20 字）"
        )
        cleaned_school = validate_text_field!(
          school_name,
          max_length: 40,
          code: "invalid_school_name",
          message: "请填写孩子就读小学名称（1 至 40 字）"
        )
        parsed_grade = parse_grade!(grade)
        visit_date = parse_visit_date!(planned_visit_date)
        campus = resolve_open_campus!(campus_id)

        # UGC text content moderation before writing DB records
        Security::ContentModerationGuard.verify_texts!(
          values: [ cleaned_nickname, cleaned_school ],
          user: user,
          campus_id: campus.id
        )

        normalized_nick = TrialPass.normalize_child_nickname(cleaned_nickname)
        pass = nil

        ActiveRecord::Base.transaction do
          locked_lead = GuestLead.lock.find(lead.id)
          existing = TrialPass.find_by(
            phone_number: locked_lead.phone_number,
            child_nickname_normalized: normalized_nick,
            status: TrialPass::STATUS_ISSUED
          )
          if existing.present?
            raise_duplicate_active_pass!(existing)
          end

          pass = TrialPass.create!(
            guest_lead: locked_lead,
            user: user,
            phone_number: locked_lead.phone_number,
            campus: campus,
            child_nickname: cleaned_nickname,
            child_nickname_normalized: normalized_nick,
            school_name: cleaned_school,
            grade: parsed_grade,
            planned_visit_date: visit_date,
            status: TrialPass::STATUS_ISSUED,
            referrer_parent_user_id: locked_lead.referrer_parent_user_id,
            referrer_student_id: locked_lead.referrer_student_id,
            referrer_campus_id: locked_lead.referrer_campus_id,
            referrer_relation_label: locked_lead.referrer_relation_label,
            referral_code: locked_lead.referral_code
          )
        end
      rescue ActiveRecord::RecordNotUnique
        existing = TrialPass.find_by(
          phone_number: User.normalize_phone(user.phone_number),
          child_nickname_normalized: normalized_nick,
          status: TrialPass::STATUS_ISSUED
        )
        raise_duplicate_active_pass!(existing) if existing.present?
        raise
      else
        reloaded_pass = TrialPass.with_associations.find(pass.id)
        notify_managers_on_booking!(reloaded_pass)
        reloaded_lead = GuestLead.with_associations.find(lead.id)

        {
          lead: Acquisition::Serializers.guest_lead_for_guest(reloaded_lead),
          trial_pass: Acquisition::Serializers.trial_pass_for_guest(reloaded_pass)
        }
      end

      # Manager TrialPass management list (Manager Tab 3 `试托线索` upper half).
      def manager_index(access:, status: nil, campus_id: nil, query: nil)
        unless access.manager?
          raise Access::DeniedError.new(code: "forbidden_role", message: "仅店长视角可管理《试托体验卡》与老带新转化台账")
        end

        all_passes = TrialPass.with_associations.recent_first.to_a
        filtered = all_passes

        normalized_status = status.to_s.strip
        if TrialPass::STATUSES.include?(normalized_status)
          filtered = filtered.select { |p| p.status == normalized_status }
        end

        cid = campus_id.to_i
        if cid.positive?
          filtered = filtered.select { |p| p.campus_id == cid }
        end

        keyword = query.to_s.strip.downcase
        if keyword.present?
          filtered = filtered.select do |p|
            p.code.downcase.include?(keyword) ||
              p.phone_number.include?(keyword) ||
              p.child_nickname.downcase.include?(keyword)
          end
        end

        {
          summary: {
            total_count: all_passes.size,
            issued_count: all_passes.count(&:issued?),
            redeemed_count: all_passes.count(&:redeemed?),
            converted_count: all_passes.count(&:converted?),
            referred_converted_count: all_passes.count { |p| p.converted? && p.referred? }
          },
          trial_passes: filtered.map { |p| Acquisition::Serializers.trial_pass_for_manager(p) }
        }
      end

      # Manager redeems a TrialPass on-site by ID or by verification code (issued -> redeemed).
      def redeem!(access:, actor:, trial_pass_id: nil, code: nil)
        unless access.manager?
          raise Access::DeniedError.new(code: "forbidden_role", message: "仅店长视角可核销《试托体验卡》")
        end

        target = locate_trial_pass!(trial_pass_id: trial_pass_id, code: code)

        ActiveRecord::Base.transaction do
          locked = TrialPass.lock.find(target.id)
          unless locked.issued?
            raise DomainError.new(
              code: "invalid_trial_pass_transition",
              message: "该《试托体验卡》（#{locked.code}）当前状态为「#{locked.status_label}」，无法重复办理到店核销。"
            )
          end

          locked.update!(
            status: TrialPass::STATUS_REDEEMED,
            redeemed_at: Time.current,
            redeemed_by_user: actor
          )
        end

        reloaded = TrialPass.with_associations.find(target.id)
        {
          trial_pass: Acquisition::Serializers.trial_pass_for_manager(reloaded)
        }
      end

      # Manager confirms enrollment conversion (redeemed -> converted) and atomically settles
      # optional referrer Student care expiry extension and/or HabitPoints reward.
      def convert!(access:, actor:, trial_pass_id:, reward_extend_days: nil, reward_habit_points: nil, reward_note: nil)
        unless access.manager?
          raise Access::DeniedError.new(code: "forbidden_role", message: "仅店长视角可确认《试托体验卡》报名转化与发放转介绍奖励")
        end

        target = TrialPass.find_by(id: trial_pass_id)
        if target.nil?
          raise DomainError.new(code: "trial_pass_not_found", message: "未找到对应的《试托体验卡》记录", status: :not_found)
        end

        extend_days = parse_non_negative_int!(
          reward_extend_days.nil? ? (target.referred? ? TrialPass::DEFAULT_REFERRAL_EXTEND_DAYS : 0) : reward_extend_days,
          max: 365,
          code: "invalid_reward_extend_days",
          message: "赠送托管顺延天数须为 0 至 365 之间的整数"
        )
        bonus_points = parse_non_negative_int!(
          reward_habit_points.nil? ? 0 : reward_habit_points,
          max: 500,
          code: "invalid_reward_habit_points",
          message: "赠送转介绍习惯积分须为 0 至 500 之间的整数"
        )
        cleaned_note = reward_note.to_s.strip
        if cleaned_note.length > 160
          raise DomainError.new(code: "invalid_reward_note", message: "转介绍奖励备注不能超过 160 字")
        end

        if cleaned_note.present?
          Security::ContentModerationGuard.verify_text!(
            content: cleaned_note,
            user: actor,
            campus_id: target.campus_id
          )
        end

        converted_pass = nil
        ActiveRecord::Base.transaction do
          locked = TrialPass.lock.find(target.id)
          unless locked.redeemed?
            message =
              if locked.issued?
                "请先办理「确认到店核销」，到店体验后再确认正式报名转化。"
              else
                "该《试托体验卡》（#{locked.code}）已完成报名转化，无法重复结算奖励。"
              end
            raise DomainError.new(code: "invalid_trial_pass_transition", message: message)
          end

          if !locked.referred? && (extend_days.positive? || bonus_points.positive?)
            raise DomainError.new(
              code: "no_referrer_for_reward",
              message: "该《试托体验卡》属于自然到访潜客，无推荐老家长可发放托管顺延或积分奖励。"
            )
          end

          new_expiry_after = nil
          reward_ledger = nil

          if locked.referred? && (extend_days.positive? || bonus_points.positive?)
            ref_student = Student.lock.find_by(id: locked.referrer_student_id)
            if ref_student.nil? || ref_student.lifecycle_status == Student::ARCHIVED
              raise DomainError.new(
                code: "referrer_student_unavailable",
                message: "推荐老家长关联的学员档案已归档或不存在，无法自动发放顺延/积分，请将顺延天数与积分设为 0 后填写线下奖励备注。"
              )
            end

            if extend_days.positive?
              ref_student.renew!(extend_days: extend_days)
              new_expiry_after = ref_student.care_expires_on
            end

            if bonus_points.positive?
              award = Incentives::HabitPointsService.award_for_referral_reward!(
                student: ref_student,
                actor: actor,
                points: bonus_points,
                title: "老带新好朋友报名奖励（#{locked.child_nickname}）"
              )
              reward_ledger = award[:ledger]
            end
          end

          final_note = build_reward_note(
            custom_note: cleaned_note,
            pass: locked,
            extend_days: extend_days,
            bonus_points: bonus_points,
            new_expiry_after: new_expiry_after
          )

          locked.update!(
            status: TrialPass::STATUS_CONVERTED,
            converted_at: Time.current,
            converted_by_user: actor,
            reward_extend_days: extend_days,
            reward_habit_points: bonus_points,
            reward_note: final_note,
            reward_student_expires_on_after: new_expiry_after,
            reward_habit_point_ledger: reward_ledger
          )
          converted_pass = locked
        end

        reloaded = TrialPass.with_associations.find(converted_pass.id)
        notify_referrer_on_conversion!(reloaded) if reloaded.referred?

        {
          trial_pass: Acquisition::Serializers.trial_pass_for_manager(reloaded)
        }
      end

      # Parent Tab 4 (`家人与邀请` lower half): share card + masked referral progress tracker.
      def parent_referrals(access:, parent_user:, student_id:)
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        today = Date.current
        can_share = student.in_care_on?(today: today)

        passes = TrialPass.with_associations
          .where(referrer_parent_user_id: parent_user.id, referrer_student_id: student.id)
          .recent_first
          .to_a

        {
          student: Students::Serializer.brief(student, today: today, include_contact_phone: false),
          can_share: can_share,
          share_card: can_share ? Acquisition::Serializers.parent_referral_share_card(
            parent_user: parent_user,
            student: student,
            binding_record: binding_record
          ) : nil,
          summary: {
            total_count: passes.size,
            issued_count: passes.count(&:issued?),
            redeemed_count: passes.count(&:redeemed?),
            converted_count: passes.count(&:converted?),
            total_reward_days: passes.sum(&:reward_extend_days),
            total_reward_points: passes.sum(&:reward_habit_points)
          },
          referrals: passes.map { |p| Acquisition::Serializers.trial_pass_for_parent(p) }
        }
      end

      private

      def locate_trial_pass!(trial_pass_id:, code:)
        if trial_pass_id.present?
          pass = TrialPass.find_by(id: trial_pass_id)
          return pass if pass.present?

          raise DomainError.new(code: "trial_pass_not_found", message: "未找到对应的《试托体验卡》记录", status: :not_found)
        end

        cleaned_code = code.to_s.strip.upcase
        if cleaned_code.empty?
          raise DomainError.new(code: "missing_code", message: "请输入或扫描电子核销码")
        end

        pass = TrialPass.find_by(code: cleaned_code)
        return pass if pass.present?

        raise DomainError.new(
          code: "trial_pass_not_found",
          message: "未找到核销码「#{cleaned_code}」对应的《试托体验卡》，请核对后重试",
          status: :not_found
        )
      end

      def parse_non_negative_int!(raw_value, max:, code:, message:)
        val = raw_value.is_a?(Integer) ? raw_value : Integer(raw_value.to_s.strip, 10)
        raise DomainError.new(code: code, message: message) if val.negative? || val > max

        val
      rescue ArgumentError, TypeError
        raise DomainError.new(code: code, message: message)
      end

      def build_reward_note(custom_note:, pass:, extend_days:, bonus_points:, new_expiry_after:)
        return custom_note if custom_note.present?
        return nil unless pass.referred?

        student_name = pass.referrer_student&.nickname.presence || "学员"
        parts = []
        if extend_days.positive?
          expiry_suffix = new_expiry_after ? "（新到期日 #{new_expiry_after.iso8601}）" : ""
          parts << "已为#{student_name}顺延托管 #{extend_days} 天#{expiry_suffix}"
        end
        if bonus_points.positive?
          parts << "赠送 #{bonus_points} 习惯积分"
        end
        parts.any? ? parts.join("，").slice(0, 160) : "已记录老带新正式报名转化"
      end

      def notify_referrer_on_conversion!(pass)
        parent = pass.referrer_parent_user
        openid = parent&.wechat_openid.to_s.strip
        return if openid.empty?

        WechatGateway.send_template_message(
          openid: openid,
          template_id: ENV.fetch("WECHAT_TEMPLATE_REFERRAL_REWARD", "tpl_referral_reward"),
          data: {
            thing1: "好朋友「#{pass.child_nickname}」已正式报名转化",
            thing2: (pass.reward_note.presence || "老带新转化奖励已发放").slice(0, 32),
            time3: Acquisition::Serializers.format_datetime(pass.converted_at)
          },
          page: Notifications::ParentNotifier.workspace_path(
            tab: "family",
            student_id: pass.referrer_student_id
          )
        )
      rescue WechatGateway::Error => e
        Rails.logger.warn(
          "[Acquisition::TrialPassService] conversion notification failed for trial_pass_id=#{pass.id}: #{e.message}"
        )
      end

      def validate_text_field!(raw_value, max_length:, code:, message:)
        cleaned = raw_value.to_s.strip
        if cleaned.empty? || cleaned.length > max_length
          raise DomainError.new(code: code, message: message)
        end
        cleaned
      end

      def parse_grade!(raw_grade)
        grade = raw_grade.is_a?(Integer) ? raw_grade : Integer(raw_grade.to_s.strip, 10)
        unless grade.between?(1, 6)
          raise DomainError.new(code: "invalid_grade", message: "请选择孩子所在年级（1 至 6 年级）")
        end
        grade
      rescue ArgumentError, TypeError
        raise DomainError.new(code: "invalid_grade", message: "请选择孩子所在年级（1 至 6 年级）")
      end

      def parse_visit_date!(raw_date)
        date = Input::IsoDate.parse!(
          raw_date,
          code: "invalid_visit_date",
          message: "请选择有效的意向到店体验日期（YYYY-MM-DD）"
        )
        if date.nil?
          raise DomainError.new(code: "invalid_visit_date", message: "请选择意向到店体验日期（YYYY-MM-DD）")
        end

        today = Date.current
        if date < today || date > today + MAX_ADVANCE_BOOKING_DAYS.days
          raise DomainError.new(
            code: "invalid_visit_date",
            message: "意向到店体验日期须在今日至未来 #{MAX_ADVANCE_BOOKING_DAYS} 天内"
          )
        end
        date
      end

      def resolve_open_campus!(campus_id)
        id = campus_id.to_i
        campus = id.positive? ? Campus.find_by(id: id, status: "open") : nil
        if campus.nil?
          raise DomainError.new(code: "invalid_campus", message: "请选择有效的在营目标校区")
        end
        campus
      end

      def raise_duplicate_active_pass!(existing)
        raise DomainError.new(
          code: "duplicate_active_trial_pass",
          message: "「#{existing.child_nickname}」已有一张待到店核销的《试托体验卡》（核销码 #{existing.code}），无需重复领取。",
          details: {
            existing_id: existing.id,
            existing_code: existing.code,
            planned_visit_date: existing.planned_visit_date&.iso8601
          }
        )
      end

      def notify_managers_on_booking!(pass)
        referrer_text =
          if pass.referred?
            banner = Acquisition::Serializers.referrer_banner_from_lead(pass)
            banner ? banner[:referrer_display_name] : "老家长推荐"
          else
            "自然到访"
          end

        Notifications::ManagerNotifier.deliver_template!(
          template_env_key: "WECHAT_TEMPLATE_TRIAL_PASS_BOOKING",
          default_template_id: "tpl_trial_pass_booking",
          data: {
            thing1: "#{pass.child_nickname}（#{pass.school_name}#{pass.grade}年级）",
            character_string2: pass.code,
            date3: pass.planned_visit_date.iso8601,
            phone_number4: pass.phone_number,
            thing5: "推荐人：#{referrer_text} · #{pass.campus&.name}".slice(0, 32)
          },
          page: Notifications::ParentNotifier.workspace_path(tab: "leads"),
          context_label: "trial_pass_booking:#{pass.id}"
        )
      end
    end
  end
end
