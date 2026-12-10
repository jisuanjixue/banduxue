module Notifications
  # Deep domain module sitting directly above the WechatGateway seam.
  # Centralizes bound-parent WeChat Service Account template fan-out (with per-recipient
  # error isolation) and canonical Mini Program workspace deep-link path construction.
  module ParentNotifier
    WORKSPACE_PAGE_PATH = "pages/workspace/index"

    module_function

    def workspace_path(tab:, student_id: nil, date: nil, leading_slash: false)
      params = {}
      params[:tab] = tab.to_s if tab.present?
      params[:student_id] = student_id.to_i if student_id.present?
      if date.present?
        params[:date] = date.respond_to?(:iso8601) ? date.iso8601 : date.to_s
      end

      prefix = leading_slash ? "/#{WORKSPACE_PAGE_PATH}" : WORKSPACE_PAGE_PATH
      query = params.to_query
      query.present? ? "#{prefix}?#{query}" : prefix
    end

    def deliver_template!(student:, template_env_key:, default_template_id:, data:, page:, context_label:)
      Notifications::TemplateDelivery.deliver_to_users!(
        users: student.bound_parents.order(:id).to_a,
        template_env_key: template_env_key,
        default_template_id: default_template_id,
        data: data,
        page: page,
        context_label: context_label
      )
    end
  end
end
