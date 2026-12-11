module Identity
  # Exchanges WeChat Mini Program login_code + phone_code through WechatGateway,
  # upserts the unified User account, syncs preset manager phone roles,
  # resolves active perspective, and issues a server-backed UserSession.
  class WechatPhoneLogin
    def self.call(login_code:, phone_code:, referral: nil, skip_guest_lead: false)
      new(
        login_code: login_code,
        phone_code: phone_code,
        referral: referral,
        skip_guest_lead: skip_guest_lead
      ).call
    end

    def initialize(login_code:, phone_code:, referral: nil, skip_guest_lead: false)
      @login_code = login_code
      @phone_code = phone_code
      @referral = referral
      @skip_guest_lead = ActiveModel::Type::Boolean.new.cast(skip_guest_lead)
    end

    def call
      identity = WechatGateway.exchange_login_and_phone(
        login_code: @login_code,
        phone_code: @phone_code
      )

      user = nil
      session = nil
      raw_token = nil
      resolved_role = nil

      normalized_phone = User.normalize_phone(identity.fetch(:phone_number))

      ActiveRecord::Base.transaction do
        user = User.find_or_initialize_by(phone_number: normalized_phone)
        user.wechat_openid = identity[:openid] if identity[:openid].present?
        user.wechat_unionid = identity[:unionid] if identity[:unionid].present?
        user.save!

        resolved_role = Identity::RoleReconciler.reconcile_on_login!(user)
        session, raw_token = UserSession.issue_for!(user: user, active_role: resolved_role)
      end

      if resolved_role == User::GUEST && !@skip_guest_lead
        Acquisition::LeadAttribution.record_authorization!(
          user: user,
          referral: @referral
        )
      end

      { user: user, session: session, token: raw_token }
    end
  end
end
