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

      Notifications::TemplateDelivery.deliver_to_users!(
        users: managers,
        template_env_key: template_env_key,
        default_template_id: default_template_id,
        data: data,
        page: page,
        context_label: context_label
      )
    end
  end
end
