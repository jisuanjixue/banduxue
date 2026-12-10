module Incentives
  # Shared JSON serializers for HabitPointRule, HonorBadge, HabitPointLedger, and StudentBadge walls.
  module Serializers
    module_function

    def habit_rule(rule)
      {
        id: rule.id,
        campus_id: rule.campus_id,
        label: rule.label,
        points: rule.points,
        active: rule.active,
        position: rule.position
      }
    end

    def honor_badge(badge)
      {
        id: badge.id,
        campus_id: badge.campus_id,
        name: badge.name,
        icon_key: badge.icon_key,
        required_total_points: badge.required_total_points,
        description: badge.description,
        active: badge.active,
        position: badge.position
      }
    end

    def ledger(entry)
      {
        id: entry.id,
        student_id: entry.student_id,
        daily_report_id: entry.daily_report_id,
        entry_type: entry.entry_type,
        points_delta: entry.points_delta,
        balance_after: entry.balance_after,
        title: entry.title,
        reward_name: entry.reward_name,
        awarded_rules: Array(entry.awarded_rules_snapshot),
        operator_name: Display::Formatting.user_name(entry.operator_user, fallback: "辅导老师"),
        created_at: entry.created_at&.iso8601,
        time_label: format_ledger_time(entry.created_at)
      }
    end

    def badge_wall(student:)
      total_earned = student.habit_points_total_earned.to_i
      unlocked_records = student.student_badges.ordered.to_a
      unlocked_by_badge_id = unlocked_records.each_with_object({}) do |sb, map|
        map[sb.honor_badge_id] = sb if sb.honor_badge_id.present?
      end

      active_definitions = student.campus.honor_badges.active.ordered.to_a
      items = active_definitions.map do |badge|
        unlocked_record = unlocked_by_badge_id[badge.id]
        unlocked = unlocked_record.present?
        remaining = unlocked ? 0 : [ badge.required_total_points - total_earned, 0 ].max
        {
          key: "badge-#{badge.id}",
          honor_badge_id: badge.id,
          student_badge_id: unlocked_record&.id,
          name: badge.name,
          icon_key: badge.icon_key,
          description: badge.description,
          required_total_points: badge.required_total_points,
          unlocked: unlocked,
          unlocked_on: unlocked_record&.unlocked_on&.iso8601,
          remaining_points: remaining
        }
      end

      # Preserve historical unlocked badges even if the campus badge definition was deactivated or removed.
      active_ids = active_definitions.map(&:id)
      unlocked_records.each do |sb|
        next if sb.honor_badge_id.present? && active_ids.include?(sb.honor_badge_id)

        items << {
          key: "unlocked-#{sb.id}",
          honor_badge_id: sb.honor_badge_id,
          student_badge_id: sb.id,
          name: sb.badge_name_snapshot,
          icon_key: sb.badge_icon_key_snapshot,
          description: "累计获得 #{sb.required_total_points_snapshot} 习惯积分",
          required_total_points: sb.required_total_points_snapshot,
          unlocked: true,
          unlocked_on: sb.unlocked_on.iso8601,
          remaining_points: 0
        }
      end

      items.sort_by { |item| [ item[:required_total_points], item[:name] ] }
    end

    def expired_readonly_notice(student)
      return nil unless student.effective_lifecycle_status(today: Date.current) == Student::EXPIRED

      {
        title: "温情留存只读模式",
        message: "#{student.nickname}的托管周期已于 #{student.care_expires_on.iso8601} 结束。您仍可随时查看过往习惯积分明细与已点亮荣誉勋章墙，如需续期恢复每日记录，请联系#{student.campus.name}（#{student.campus.contact_phone}）。",
        campus_name: student.campus.name,
        contact_phone: student.campus.contact_phone,
        care_expires_on: student.care_expires_on.iso8601
      }
    end

    def format_ledger_time(timestamp)
      return "" if timestamp.nil?

      timestamp.in_time_zone(Display::Formatting::TIME_ZONE).strftime("%m-%d %H:%M")
    end
  end
end
