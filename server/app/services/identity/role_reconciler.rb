module Identity
  # Single deep module owning all UserRole grant/revoke rules and User/UserSession
  # active_role reconciliation across login, tutor whitelist changes, and parent bindings.
  class RoleReconciler
    def self.reconcile_on_login!(user)
      sync_initial_manager_role!(user)

      if TutorAssignment.where(user_id: user.id).exists?
        sync_tutor_role!(user)
      end
      if ParentStudentBinding.where(user_id: user.id).exists?
        sync_parent_role!(user)
      end

      reconcile_active_roles!(user)
    end

    def self.sync_tutor_role!(user)
      has_active_assignment = TutorAssignment.where(user_id: user.id, active: true).exists?
      set_role_state!(user: user, role: User::TUTOR, active: has_active_assignment)
    end

    def self.sync_parent_role!(user, promote_session: nil, switch_to_parent: false)
      has_bindings = ParentStudentBinding.where(user_id: user.id).exists?
      set_role_state!(
        user: user,
        role: User::PARENT,
        active: has_bindings,
        promote_session: promote_session,
        switch_to_role: switch_to_parent
      )
    end

    def self.sync_initial_manager_role!(user)
      preset_phones = Array(Rails.configuration.x.banduxue.initial_manager_phones).map(&:to_s)
      return unless preset_phones.include?(user.phone_number)

      set_role_state!(user: user, role: User::MANAGER, active: true)
    end
    private_class_method :sync_initial_manager_role!

    def self.set_role_state!(user:, role:, active:, promote_session: nil, switch_to_role: false)
      role_record = user.user_roles.find_or_initialize_by(role: role)

      if active
        if role_record.new_record? || !role_record.active?
          role_record.active = true
          role_record.save!
          user.user_roles.reset
        end

        if switch_to_role || user.active_role == User::GUEST
          user.update!(active_role: role) if user.active_role != role
        end
        if promote_session.present? && (switch_to_role || promote_session.active_role == User::GUEST)
          promote_session.update!(active_role: role) if promote_session.active_role != role
        end
      elsif role_record.persisted? && role_record.active?
        role_record.update!(active: false)
        user.user_roles.reset
        reconcile_active_roles!(user)
      end
    end
    private_class_method :set_role_state!

    def self.reconcile_active_roles!(user)
      available = user.available_roles
      resolved = user.resolved_active_role
      user.update!(active_role: resolved) if user.active_role != resolved
      user.user_sessions.active.where.not(active_role: available).update_all(
        active_role: resolved,
        updated_at: Time.current
      )
      resolved
    end
    private_class_method :reconcile_active_roles!
  end
end
