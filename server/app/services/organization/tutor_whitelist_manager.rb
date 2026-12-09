module Organization
  # Manages tutor phone whitelist records and keeps each User's `tutor` role
  # synchronized atomically on add, edit, phone change, and deactivation.
  class TutorWhitelistManager
    def self.create!(campus:, tutor_name:, phone_number:, care_group: nil, active: true)
      normalized_phone = User.normalize_phone(phone_number)

      ActiveRecord::Base.transaction do
        user = find_or_create_user!(normalized_phone, tutor_name)
        assignment = TutorAssignment.create!(
          user: user,
          campus: campus,
          care_group: care_group,
          tutor_name: tutor_name,
          phone_number: normalized_phone,
          active: active
        )
        sync_tutor_role_for!(user)
        assignment
      end
    end

    def self.update!(assignment:, attributes:)
      ActiveRecord::Base.transaction do
        previous_user = assignment.user
        attrs = attributes.to_h.symbolize_keys

        if attrs.key?(:phone_number)
          normalized_phone = User.normalize_phone(attrs[:phone_number])
          attrs[:phone_number] = normalized_phone
          if normalized_phone != previous_user.phone_number
            new_user = find_or_create_user!(normalized_phone, attrs[:tutor_name] || assignment.tutor_name)
            attrs[:user] = new_user
          end
        end

        assignment.update!(attrs)
        sync_tutor_role_for!(assignment.user)
        sync_tutor_role_for!(previous_user) if previous_user.id != assignment.user_id
        assignment
      end
    end

    def self.sync_tutor_role_for!(user)
      has_active_assignment = TutorAssignment.where(user_id: user.id, active: true).exists?
      role_record = user.user_roles.find_or_initialize_by(role: User::TUTOR)

      if has_active_assignment
        role_record.active = true
        role_record.save!
      elsif role_record.persisted?
        role_record.update!(active: false)
        resolved = user.resolved_active_role
        user.update!(active_role: resolved) if user.active_role != resolved
      end
    end

    def self.find_or_create_user!(normalized_phone, tutor_name)
      user = User.find_or_initialize_by(phone_number: normalized_phone)
      user.display_name = tutor_name.to_s.strip if user.display_name.blank?
      user.save!
      user
    end
    private_class_method :find_or_create_user!
  end
end
