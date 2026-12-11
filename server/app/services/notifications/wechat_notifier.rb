module Notifications
  # Deep domain module sitting directly above the WechatGateway seam.
  # Owns ALL WeChat Service Account template delivery (for Student bound Parents,
  # active Managers, or explicit User recipients) with per-recipient error isolation,
  # and serves as the single authoritative builder for Mini Program workspace paths.
  module WechatNotifier
    WORKSPACE_PAGE_PATH = "pages/workspace/index"

    module_function

    def workspace_path(tab: nil, student_id: nil, date: nil, referral_code: nil, scene: nil, leading_slash: false)
      params = {}
      params[:tab] = tab.to_s if tab.present?
      params[:student_id] = student_id.to_i if student_id.present?
      if date.present?
        params[:date] = date.respond_to?(:iso8601) ? date.iso8601 : date.to_s
      end
      params[:referral_code] = referral_code.to_s if referral_code.present?
      params[:scene] = scene.to_s if scene.present?

      prefix = leading_slash ? "/#{WORKSPACE_PAGE_PATH}" : WORKSPACE_PAGE_PATH
      query = params.to_query
      query.present? ? "#{prefix}?#{query}" : prefix
    end

    # Delivers a WeChat template message to a semantic audience:
    # - `to: student` (Student) -> all bound Parents of that Student
    # - `to: :managers`         -> all active Managers
    # - `to: user` / `[users]`  -> explicit User recipient(s)
    def deliver!(to:, template_env_key:, default_template_id:, data:, page:, context_label:)
      recipients = resolve_recipients(to)
      result = { attempted: 0, delivered: 0, failed: 0 }
      return result if recipients.empty?

      template_id = ENV.fetch(template_env_key, default_template_id)

      recipients.each do |user|
        openid = resolve_delivery_openid(user)
        next if openid.empty?

        result[:attempted] += 1
        begin
          WechatGateway.send_template_message(
            openid: openid,
            template_id: template_id,
            data: data,
            page: page
          )
          result[:delivered] += 1
        rescue WechatGateway::Error => e
          result[:failed] += 1
          Rails.logger.warn(
            "[Notifications::WechatNotifier] #{context_label} failed for user_id=#{user.id}: #{e.message}"
          )
        end
      end

      result
    end

    # Prefer the verified Official Service Account openid for live template push.
    # Only fall back to the Mini Program openid under the deterministic FakeAdapter.
    def resolve_delivery_openid(user)
      service_openid = user.wechat_service_openid.to_s.strip
      return service_openid unless service_openid.empty?
      return user.wechat_openid.to_s.strip if WechatGateway.adapter_name == "fake"

      ""
    end
    private_class_method :resolve_delivery_openid

    def resolve_recipients(audience)
      case audience
      when nil
        []
      when :managers
        User.joins(:user_roles)
          .where(user_roles: { role: User::MANAGER, active: true })
          .distinct
          .order(:id)
          .to_a
      when Student
        audience.bound_parents.order(:id).to_a
      when User
        [ audience ]
      when Array
        users = audience.compact
        unless users.all? { |u| u.is_a?(User) }
          raise ArgumentError, "Notifications::WechatNotifier audience array must contain only User records"
        end
        users.uniq(&:id).sort_by { |u| u.id.to_i }
      else
        raise ArgumentError, "Unsupported Notifications::WechatNotifier audience: #{audience.inspect}"
      end
    end
    private_class_method :resolve_recipients
  end
end
