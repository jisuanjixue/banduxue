module Identity
  # Personal-entity pilot authentication seam (ADR-0012):
  # Uses WeChat Mini Program `wx.login()` verified OpenID without requiring enterprise
  # `getPhoneNumber` API access. Strictly gated behind `PILOT_OPENID_AUTH_ENABLED=true`.
  #
  # Flow:
  # 1) Returning user whose `wechat_openid` is already bound -> immediate 1-tap login.
  # 2) First-time Parent arriving via a valid `ParentBindingInvitation` token -> binds
  #    their entered 11-digit mobile to their real OpenID without needing a staff passcode.
  # 3) First-time Staff (Manager/Tutor) -> requires matching `PILOT_ACTIVATION_PASSCODE`
  #    and a phone present in `INITIAL_MANAGER_PHONES` or active `TutorAssignment`.
  class PilotOpenidLogin
    def self.call(
      login_code:,
      phone_number: nil,
      passcode: nil,
      invitation_token: nil,
      referral: nil,
      skip_guest_lead: false
    )
      new(
        login_code: login_code,
        phone_number: phone_number,
        passcode: passcode,
        invitation_token: invitation_token,
        referral: referral,
        skip_guest_lead: skip_guest_lead
      ).call
    end

    def initialize(
      login_code:,
      phone_number: nil,
      passcode: nil,
      invitation_token: nil,
      referral: nil,
      skip_guest_lead: false
    )
      @login_code = login_code
      @phone_number = phone_number.to_s.strip
      @passcode = passcode.to_s.strip
      @invitation_token = invitation_token.to_s.strip
      @referral = referral
      @skip_guest_lead = ActiveModel::Type::Boolean.new.cast(skip_guest_lead)
    end

    def call
      unless Rails.configuration.x.banduxue.pilot_openid_auth_enabled
        raise DomainError.new(
          code: "pilot_auth_disabled",
          message: "当前环境未开启个人体验版 OpenID 登录，请使用微信手机号一键登录",
          http_status: :forbidden
        )
      end

      identity = WechatGateway.exchange_login_code(login_code: @login_code)
      openid = identity.fetch(:openid)
      unionid = identity[:unionid]

      existing_by_openid = User.find_by(wechat_openid: openid)
      if existing_by_openid.present?
        return issue_session_for!(user: existing_by_openid, openid: openid, unionid: unionid)
      end

      # First-time OpenID binding requires a valid 11-digit phone number.
      if @phone_number.empty?
        raise DomainError.new(
          code: "pilot_activation_required",
          message: "首次体验版登录需完成身份激活：请输入手机号与试点口令，或直接点开老师发来的家长邀请卡绑定"
        )
      end

      normalized_phone = User.normalize_phone(@phone_number)
      unless normalized_phone.match?(/\A1\d{10}\z/)
        raise DomainError.new(
          code: "invalid_phone_number",
          message: "请输入有效的 11 位大陆手机号"
        )
      end

      authorize_first_time_binding!(normalized_phone)

      user = User.find_or_initialize_by(phone_number: normalized_phone)
      if user.persisted? && user.wechat_openid.present? && user.wechat_openid != openid
        raise DomainError.new(
          code: "phone_already_bound",
          message: "该手机号已绑定其他微信账号，请联系校区管理员核对",
          http_status: :conflict
        )
      end

      issue_session_for!(user: user, openid: openid, unionid: unionid)
    end

    private

    def authorize_first_time_binding!(normalized_phone)
      if @invitation_token.present?
        invitation = ParentBindingInvitation.find_by(token: @invitation_token)
        unless invitation&.usable?
          raise DomainError.new(
            code: "invalid_invitation",
            message: "家庭绑定邀请链接已失效或已过期，请联系老师重新发送"
          )
        end
        return true
      end

      expected_passcode = Rails.configuration.x.banduxue.pilot_activation_passcode
      if expected_passcode.empty?
        raise DomainError.new(
          code: "pilot_passcode_unconfigured",
          message: "服务端尚未配置试点激活口令（PILOT_ACTIVATION_PASSCODE）",
          http_status: :unprocessable_entity
        )
      end

      unless @passcode.present? &&
             @passcode.bytesize == expected_passcode.bytesize &&
             ActiveSupport::SecurityUtils.secure_compare(@passcode, expected_passcode)
        raise DomainError.new(
          code: "invalid_pilot_passcode",
          message: "试点激活口令不正确，请向校区管理员确认后重试",
          http_status: :unauthorized
        )
      end

      preset_managers = Array(Rails.configuration.x.banduxue.initial_manager_phones).map { |p| User.normalize_phone(p) }
      is_preset_manager = preset_managers.include?(normalized_phone)
      is_whitelisted_tutor = TutorAssignment.active.joins(:user).where(users: { phone_number: normalized_phone }).exists? ||
                             TutorAssignment.active.where(phone_number: normalized_phone).exists?
      is_existing_user = User.exists?(phone_number: normalized_phone)

      unless is_preset_manager || is_whitelisted_tutor || is_existing_user
        raise DomainError.new(
          code: "pilot_phone_not_whitelisted",
          message: "该手机号尚未登记为试点管理员或辅导老师，家长请直接点击老师发来的邀请卡片完成绑定"
        )
      end

      true
    end

    def issue_session_for!(user:, openid:, unionid:)
      session = nil
      raw_token = nil
      resolved_role = nil

      ActiveRecord::Base.transaction do
        user.wechat_openid = openid if openid.present?
        user.wechat_unionid = unionid if unionid.present?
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
