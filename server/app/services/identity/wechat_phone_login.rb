module Identity
  # Exchanges WeChat Mini Program login_code + phone_code through WechatGateway,
  # upserts the unified User account, syncs preset manager phone roles,
  # resolves active perspective, and issues a server-backed UserSession.
  class WechatPhoneLogin
    def self.call(login_code:, phone_code:, referral_code: nil, scene: nil, referrer_parent_id: nil, referrer_student_id: nil)
      new(
        login_code: login_code,
        phone_code: phone_code,
        referral_code: referral_code,
        scene: scene,
        referrer_parent_id: referrer_parent_id,
        referrer_student_id: referrer_student_id
      ).call
    end

    def initialize(login_code:, phone_code:, referral_code: nil, scene: nil, referrer_parent_id: nil, referrer_student_id: nil)
      @login_code = login_code
      @phone_code = phone_code
      @referral_code = referral_code
      @scene = scene
      @referrer_parent_id = referrer_parent_id
      @referrer_student_id = referrer_student_id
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

      if resolved_role == User::GUEST
        Acquisition::GuestDiagnosisService.record_guest_authorization!(
          user: user,
          referral_code: @referral_code,
          scene: @scene,
          referrer_parent_id: @referrer_parent_id,
          referrer_student_id: @referrer_student_id
        )
      end

      { user: user, session: session, token: raw_token }
    end
  end
end
