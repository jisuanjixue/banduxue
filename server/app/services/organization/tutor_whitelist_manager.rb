module Organization
  # Internal transactional primitive managing tutor phone whitelist records and keeping
  # each User's `tutor` role and CareGroup `lead_tutor_user_id` synchronized atomically.
  #
  # Production controllers MUST call `Organization::Directory` (which enforces Access::Scope
  # and campus-scoped ContentModerationGuard before delegating here). Direct `.create!` /
  # `.update!` entrypoints remain intact for seeds and integration test fixtures.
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
        Identity::RoleReconciler.sync_tutor_role!(user)
        assignment
      end
    end

    def self.update!(assignment:, attributes:)
      ActiveRecord::Base.transaction do
        previous_user = assignment.user
        previous_campus_id = assignment.campus_id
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
        Identity::RoleReconciler.sync_tutor_role!(assignment.user)
        clear_stale_lead_tutor!(user_id: assignment.user_id, campus_id: assignment.campus_id)
        if previous_user.id != assignment.user_id
          Identity::RoleReconciler.sync_tutor_role!(previous_user)
          clear_stale_lead_tutor!(user_id: previous_user.id, campus_id: previous_campus_id)
        elsif previous_campus_id != assignment.campus_id
          clear_stale_lead_tutor!(user_id: previous_user.id, campus_id: previous_campus_id)
        end
        assignment
      end
    end

    def self.clear_stale_lead_tutor!(user_id:, campus_id:)
      return if TutorAssignment.where(user_id: user_id, campus_id: campus_id, active: true).exists?

      CareGroup.where(campus_id: campus_id, lead_tutor_user_id: user_id).update_all(lead_tutor_user_id: nil)
    end
    private_class_method :clear_stale_lead_tutor!

    def self.find_or_create_user!(normalized_phone, tutor_name)
      user = User.find_or_initialize_by(phone_number: normalized_phone)
      user.display_name = tutor_name.to_s.strip if user.display_name.blank?
      user.save!
      user
    end
    private_class_method :find_or_create_user!
  end
end
