module Notifications
  # Shared low-level WeChat Service Account template fan-out helper sitting directly
  # above the WechatGateway seam, with per-recipient error isolation.
  module TemplateDelivery
    module_function

    def deliver_to_users!(users:, template_env_key:, default_template_id:, data:, page:, context_label:)
      recipients = Array(users).compact
      result = { attempted: 0, delivered: 0, failed: 0 }
      return result if recipients.empty?

      template_id = ENV.fetch(template_env_key, default_template_id)

      recipients.each do |user|
        openid = user.wechat_openid.to_s.strip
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
            "[Notifications::TemplateDelivery] #{context_label} failed for user_id=#{user.id}: #{e.message}"
          )
        end
      end

      result
    end
  end
end
