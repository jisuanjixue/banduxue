module Incentives
  # Deep domain module owning atomic DailyReport HabitPoints awards, cumulative
  # HonorBadge unlocking, offline reward redemptions, and Staff/Parent balance queries.
  class HabitPointsService
    class << self
      def normalize_and_validate_rules!(campus:, raw_ids:)
        ids = Array(raw_ids).map(&:to_i).select(&:positive?).uniq
        return [] if ids.empty?

        rules = campus.habit_point_rules.active.where(id: ids).ordered.to_a
        if rules.size != ids.size
          raise DomainError.new(
            code: "invalid_habit_rule",
            message: "所选习惯积分快捷标签不存在、已停用或不属于本校区"
          )
        end

        rules
      end

      # Called atomically INSIDE DailyReports::Publishing.confirm_send!'s locked transaction.
      # Guarantees idempotency per DailyReport via both explicit check and partial unique DB index.
      def award_for_daily_report!(student:, daily_report:, rule_ids:, actor:)
        rules = normalize_and_validate_rules!(campus: student.campus, raw_ids: rule_ids)
        if rules.empty?
          return {
            awarded_points: 0,
            balance_after: student.habit_points_balance,
            total_earned_after: student.habit_points_total_earned,
            newly_unlocked_badges: []
          }
        end

        existing_ledger = HabitPointLedger.find_by(
          daily_report_id: daily_report.id,
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD
        )
        if existing_ledger.present?
          return {
            awarded_points: existing_ledger.points_delta,
            balance_after: student.habit_points_balance,
            total_earned_after: student.habit_points_total_earned,
            newly_unlocked_badges: []
          }
        end

        total_delta = rules.sum(&:points)
        new_balance = student.habit_points_balance + total_delta
        new_total_earned = student.habit_points_total_earned + total_delta

        student.update!(
          habit_points_balance: new_balance,
          habit_points_total_earned: new_total_earned
        )

        rules_snapshot = rules.map do |r|
          { rule_id: r.id, label: r.label, points: r.points }
        end
        labels_text = rules.map { |r| "#{r.label}+#{r.points}" }.join("、")
        title = "每日学情日报达标（#{labels_text}）".slice(0, 140)

        ledger = HabitPointLedger.create!(
          campus_id: student.campus_id,
          student_id: student.id,
          daily_report_id: daily_report.id,
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          points_delta: total_delta,
          balance_after: new_balance,
          title: title,
          awarded_rules_snapshot: rules_snapshot,
          operator_user: actor
        )

        newly_unlocked = unlock_eligible_badges!(student: student, ledger: ledger)

        {
          awarded_points: total_delta,
          balance_after: new_balance,
          total_earned_after: new_total_earned,
          newly_unlocked_badges: newly_unlocked.map do |sb|
            {
              student_badge_id: sb.id,
              honor_badge_id: sb.honor_badge_id,
              name: sb.badge_name_snapshot,
              icon_key: sb.badge_icon_key_snapshot,
              required_total_points: sb.required_total_points_snapshot,
              unlocked_on: sb.unlocked_on.iso8601
            }
          end
        }
      end

      def staff_summary(access:, student_id:)
        student = Mistakes::Book.load_and_authorize_staff_student!(access: access, student_id: student_id)
        build_summary_payload(student: student, include_readonly_notice: false)
      end

      def parent_summary(access:, student_id:)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        build_summary_payload(student: student, include_readonly_notice: true)
      end

      def redeem_offline!(access:, actor:, student_id:, points:, reward_name:)
        student = Mistakes::Book.load_and_authorize_staff_student!(access: access, student_id: student_id)
        if student.effective_lifecycle_status(today: Date.current) == Student::ARCHIVED
          raise DomainError.new(
            code: "student_archived",
            message: "已归档学员暂不可办理线下积分核销"
          )
        end

        deduct_points = parse_positive_integer!(points)
        cleaned_reward = reward_name.to_s.strip
        if cleaned_reward.empty? || cleaned_reward.length > 80
          raise DomainError.new(
            code: "invalid_reward_name",
            message: "请填写兑换实物奖品名称（1 至 80 字）"
          )
        end

        Security::ContentModerationGuard.verify_text!(content: cleaned_reward, user: actor)

        ledger = nil
        ActiveRecord::Base.transaction do
          student.lock!
          if deduct_points > student.habit_points_balance
            raise DomainError.new(
              code: "insufficient_habit_points",
              message: "当前可用习惯积分余额仅剩 #{student.habit_points_balance} 分，不足以核销 #{deduct_points} 分"
            )
          end

          new_balance = student.habit_points_balance - deduct_points
          # Offline redemption deducts available balance ONLY; never reduces total_earned or revokes badges.
          student.update!(habit_points_balance: new_balance)

          ledger = HabitPointLedger.create!(
            campus_id: student.campus_id,
            student_id: student.id,
            entry_type: HabitPointLedger::TYPE_OFFLINE_REDEMPTION,
            points_delta: -deduct_points,
            balance_after: new_balance,
            title: "线下兑奖核销：#{cleaned_reward}".slice(0, 140),
            reward_name: cleaned_reward,
            operator_user: actor
          )
        end

        reloaded_ledger = HabitPointLedger.with_associations.find(ledger.id)
        build_summary_payload(student: student.reload, include_readonly_notice: false).merge(
          ledger: Incentives::Serializers.ledger(reloaded_ledger)
        )
      end

      private

      def build_summary_payload(student:, include_readonly_notice:)
        ledgers = student.habit_point_ledgers.with_associations.recent_first.limit(50)
        payload = {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          balance: student.habit_points_balance,
          total_earned: student.habit_points_total_earned,
          badges: Incentives::Serializers.badge_wall(student: student),
          ledgers: ledgers.map { |entry| Incentives::Serializers.ledger(entry) }
        }
        if include_readonly_notice
          payload[:readonly_expired_notice] = Incentives::Serializers.expired_readonly_notice(student)
        end
        payload
      end

      def parse_positive_integer!(raw)
        parsed = raw.is_a?(Integer) ? raw : Integer(raw.to_s.strip, 10)
        raise DomainError.new(code: "invalid_redeem_points", message: "核销扣减分值须为大于 0 的整数") unless parsed.positive?

        parsed
      rescue ArgumentError, TypeError
        raise DomainError.new(code: "invalid_redeem_points", message: "核销扣减分值须为大于 0 的整数")
      end

      def unlock_eligible_badges!(student:, ledger:)
        already_unlocked_ids = student.student_badges.where.not(honor_badge_id: nil).pluck(:honor_badge_id)
        eligible_badges = student.campus.honor_badges
          .active
          .where("required_total_points <= ?", student.habit_points_total_earned)
          .where.not(id: already_unlocked_ids)
          .ordered
          .to_a

        now = Time.current
        today = Date.current
        eligible_badges.map do |badge|
          student.student_badges.create!(
            campus_id: student.campus_id,
            honor_badge: badge,
            badge_name_snapshot: badge.name,
            badge_icon_key_snapshot: badge.icon_key,
            required_total_points_snapshot: badge.required_total_points,
            earned_total_points_at_unlock: student.habit_points_total_earned,
            unlocked_on: today,
            unlocked_at: now,
            source_ledger: ledger
          )
        end
      end
    end
  end
end
