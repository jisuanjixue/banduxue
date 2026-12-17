module Incentives
  # Manager-only CRUD module for Campus HabitPointRule tags and HonorBadge thresholds.
  class CampusConfigManager
    class << self
      def list_rules(campus: nil, campus_id: nil)
        campus = resolve_campus!(campus: campus, campus_id: campus_id)
        {
          campus_id: campus.id,
          habit_point_rules: campus.habit_point_rules.ordered.map { |r| Incentives::Serializers.habit_rule(r) }
        }
      end

      def create_rule!(actor:, label:, points:, campus: nil, campus_id: nil, position: nil, active: true)
        campus = resolve_campus!(campus: campus, campus_id: campus_id)
        Security::ContentModerationGuard.verify_text!(content: label, user: actor)

        next_pos = position.nil? ? ((campus.habit_point_rules.maximum(:position) || 0) + 1) : position.to_i
        rule = campus.habit_point_rules.create!(
          label: label,
          points: parse_positive_integer!(points, code: "invalid_rule_points", message: "单次习惯积分分值须为正整数"),
          position: next_pos,
          active: cast_bool(active)
        )
        { habit_point_rule: Incentives::Serializers.habit_rule(rule) }
      end

      def update_rule!(rule_id:, actor:, attributes:, campus: nil, campus_id: nil)
        campus = resolve_campus!(campus: campus, campus_id: campus_id)
        rule = campus.habit_point_rules.find(rule_id)

        updates = {}
        if attributes.key?(:label)
          Security::ContentModerationGuard.verify_text!(content: attributes[:label], user: actor)
          updates[:label] = attributes[:label]
        end
        if attributes.key?(:points)
          updates[:points] = parse_positive_integer!(attributes[:points], code: "invalid_rule_points", message: "单次习惯积分分值须为正整数")
        end
        updates[:active] = cast_bool(attributes[:active]) if attributes.key?(:active)
        updates[:position] = attributes[:position].to_i if attributes.key?(:position)

        rule.update!(updates) if updates.any?
        { habit_point_rule: Incentives::Serializers.habit_rule(rule) }
      end

      def destroy_rule!(rule_id:, campus: nil, campus_id: nil)
        campus = resolve_campus!(campus: campus, campus_id: campus_id)
        rule = campus.habit_point_rules.find(rule_id)
        rule.destroy!
        { deleted_id: rule.id }
      end

      def list_badges(campus: nil, campus_id: nil)
        campus = resolve_campus!(campus: campus, campus_id: campus_id)
        {
          campus_id: campus.id,
          available_icon_keys: HonorBadge::ICON_KEYS,
          honor_badges: campus.honor_badges.ordered.map { |b| Incentives::Serializers.honor_badge(b) }
        }
      end

      def create_badge!(actor:, name:, required_total_points:, campus: nil, campus_id: nil, icon_key: "award", description: "", position: nil, active: true)
        campus = resolve_campus!(campus: campus, campus_id: campus_id)
        Security::ContentModerationGuard.verify_texts!(values: [ name, description ], user: actor)

        next_pos = position.nil? ? ((campus.honor_badges.maximum(:position) || 0) + 1) : position.to_i
        badge = campus.honor_badges.create!(
          name: name,
          icon_key: icon_key.presence || "award",
          required_total_points: parse_positive_integer!(
            required_total_points,
            code: "invalid_badge_threshold",
            message: "荣誉勋章解锁所需累计正积分须为正整数"
          ),
          description: description.to_s,
          position: next_pos,
          active: cast_bool(active)
        )
        { honor_badge: Incentives::Serializers.honor_badge(badge) }
      end

      def update_badge!(badge_id:, actor:, attributes:, campus: nil, campus_id: nil)
        campus = resolve_campus!(campus: campus, campus_id: campus_id)
        badge = campus.honor_badges.find(badge_id)

        texts = []
        updates = {}
        if attributes.key?(:name)
          updates[:name] = attributes[:name]
          texts << attributes[:name]
        end
        if attributes.key?(:description)
          updates[:description] = attributes[:description].to_s
          texts << attributes[:description]
        end
        Security::ContentModerationGuard.verify_texts!(values: texts, user: actor) if texts.any?

        updates[:icon_key] = attributes[:icon_key].to_s.strip if attributes.key?(:icon_key)
        if attributes.key?(:required_total_points)
          updates[:required_total_points] = parse_positive_integer!(
            attributes[:required_total_points],
            code: "invalid_badge_threshold",
            message: "荣誉勋章解锁所需累计正积分须为正整数"
          )
        end
        updates[:active] = cast_bool(attributes[:active]) if attributes.key?(:active)
        updates[:position] = attributes[:position].to_i if attributes.key?(:position)

        badge.update!(updates) if updates.any?
        { honor_badge: Incentives::Serializers.honor_badge(badge) }
      end

      def destroy_badge!(badge_id:, campus: nil, campus_id: nil)
        campus = resolve_campus!(campus: campus, campus_id: campus_id)
        badge = campus.honor_badges.find(badge_id)
        badge.destroy!
        { deleted_id: badge.id }
      end

      def parse_positive_integer!(raw, code:, message:)
        parsed = raw.is_a?(Integer) ? raw : Integer(raw.to_s.strip, 10)
        raise DomainError.new(code: code, message: message) unless parsed.positive?

        parsed
      rescue ArgumentError, TypeError
        raise DomainError.new(code: code, message: message)
      end

      private

      def resolve_campus!(campus:, campus_id:)
        campus || Campus.find(campus_id)
      end

      def cast_bool(val)
        ActiveModel::Type::Boolean.new.cast(val) == true
      end
    end
  end
end
