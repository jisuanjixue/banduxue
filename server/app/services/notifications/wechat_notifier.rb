module Notifications
  # Deep domain module sitting directly above the WechatGateway seam.
  # Owns ALL WeChat Service Account template delivery (for Student bound Parents,
  # Campus-scoped Managers + Brand Owners, Brand Owners only, or explicit User recipients)
  # with per-recipient error isolation, template data normalization, Official Account
  # openid binding sync, and canonical Mini Program workspace deep-link generation.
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
    # - `to: student` (Student)  -> all bound Parents of that Student
    # - `to: campus`  (Campus)   -> Brand Owners + active Managers assigned to that Campus (ADR-0008)
    # - `to: :brand_owners`      -> Brand Owners only (e.g. brand-wide financial audit alerts)
    # - `to: user` / `[users]`   -> explicit User recipient(s)
    #
    # Unscoped brand-wide `:managers` broadcasts are intentionally forbidden to prevent
    # cross-campus privacy leaks (ADR-0008).
    def deliver!(to:, template_env_key:, default_template_id:, data:, page:, context_label:)
      recipients = resolve_recipients(to)
      result = { attempted: 0, delivered: 0, failed: 0 }
      return result if recipients.empty?

      template_id = ENV.fetch(template_env_key, default_template_id)
      normalized_data = normalize_template_data(data)

      recipients.each do |user|
        openid = resolve_delivery_openid(user)
        next if openid.empty?

        result[:attempted] += 1
        begin
          response = WechatGateway.send_template_message(
            openid: openid,
            template_id: template_id,
            data: normalized_data,
            page: page
          )
          result[:delivered] += 1 unless response.is_a?(Hash) && response[:delivered] == false
        rescue WechatGateway::Error => e
          result[:failed] += 1
          Rails.logger.warn(
            "[Notifications::WechatNotifier] #{context_label} failed for user_id=#{user.id}: #{e.message}"
          )
        end
      end

      result
    end

    # Processes inbound WeChat Official Service Account XML push events (`subscribe`, `scan`,
    # `unsubscribe`) by delegating XML protocol parsing to WechatGateway and keeping
    # `User#wechat_service_openid` synchronized via Open Platform `wechat_unionid`.
    def handle_service_event!(raw_xml)
      event = WechatGateway.parse_service_event_xml(raw_xml)
      return :ignored if event.nil?

      service_openid = event[:service_openid]
      case event[:event]
      when "subscribe", "scan"
        unionid = WechatGateway.fetch_service_user_unionid(service_openid: service_openid)
        return :ignored if unionid.blank?

        user = User.find_by(wechat_unionid: unionid)
        return :unmatched if user.nil?

        user.update!(wechat_service_openid: service_openid)
        :bound
      when "unsubscribe"
        User.where(wechat_service_openid: service_openid).update_all(wechat_service_openid: nil)
        :unbound
      else
        :ignored
      end
    rescue WechatGateway::Error => e
      Rails.logger.warn("[Notifications::WechatNotifier] service event unionid lookup failed: #{e.message}")
      :failed
    end

    # Normalizes caller-supplied template fields into consistent flat strings across both
    # FakeAdapter and LiveAdapter (unwrapping `{ value: ... }` hashes and capping `thing*` at 20 chars).
    def normalize_template_data(raw_data)
      return {} unless raw_data.is_a?(Hash)

      raw_data.each_with_object({}) do |(key, entry), acc|
        raw_val = entry.is_a?(Hash) ? (entry[:value] || entry["value"]).to_s : entry.to_s
        formatted = key.to_s.start_with?("thing") ? raw_val.slice(0, 20) : raw_val
        acc[key] = formatted
      end
    end
    private_class_method :normalize_template_data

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
      when :brand_owners
        Access::Scope.brand_owners.to_a
      when Campus
        Access::Scope.managers_for_campus(audience).to_a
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
        raise ArgumentError,
          "Unsupported Notifications::WechatNotifier audience: #{audience.inspect} " \
          "(pass a Campus for campus-scoped managers, :brand_owners, a Student, or User(s))"
      end
    end
    private_class_method :resolve_recipients
  end
end
