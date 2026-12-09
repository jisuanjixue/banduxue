module Identity
  # Exchanges WeChat Mini Program login_code + phone_code through WechatGateway,
  # upserts the unified User account, syncs preset manager phone roles,
  # resolves active perspective, and issues a server-backed UserSession.
  class WechatPhoneLogin
    def self.call(login_code:, phone_code:)
      new(login_code: login_code, phone_code: phone_code).call
    end

    def initialize(login_code:, phone_code:)
      @login_code = login_code
      @phone_code = phone_code
    end

    def call
      identity = WechatGateway.exchange_login_and_phone(
        login_code: @login_code,
        phone_code: @phone_code
      )

      user = nil
      session = nil
      raw_token = nil

      normalized_phone = User.normalize_phone(identity.fetch(:phone_number))

      ActiveRecord::Base.transaction do
        user = User.find_or_initialize_by(phone_number: normalized_phone)
        user.wechat_openid = identity[:openid] if identity[:openid].present?
        user.wechat_unionid = identity[:unionid] if identity[:unionid].present?
        user.save!

        user.sync_initial_manager_role!
        if user.tutor_assignments.exists?
          Organization::TutorWhitelistManager.sync_tutor_role_for!(user)
        end
        if user.parent_student_bindings.exists?
          Family::BindingManager.sync_parent_role_for!(user)
        end
        resolved_role = user.resolved_active_role
        user.update!(active_role: resolved_role) if user.active_role != resolved_role

        session, raw_token = UserSession.issue_for!(user: user, active_role: resolved_role)
      end

      { user: user, session: session, token: raw_token }
    end
  end
end
