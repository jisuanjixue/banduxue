module Notifications
  # Fan-out WeChat Service Account template notifications to active Managers
  # (e.g., real-time TrialPass booking alerts), isolating per-recipient gateway errors.
  module ManagerNotifier
    module_function

    def deliver_template!(template_env_key:, default_template_id:, data:, page:, context_label:)
      managers = User.joins(:user_roles)
        .where(user_roles: { role: User::MANAGER })
        .distinct
        .order(:id)
        .to_a

      result = { attempted: 0, delivered: 0, failed: 0 }
      return result if managers.empty?

      template_id = ENV.fetch(template_env_key, default_template_id)

      managers.each do |manager|
        openid = manager.wechat_openid.to_s.strip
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
            "[Notifications::ManagerNotifier] #{context_label} failed for manager_id=#{manager.id}: #{e.message}"
          )
        end
      end

      result
    end
  end
end
