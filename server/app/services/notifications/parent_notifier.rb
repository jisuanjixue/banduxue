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
      parents = student.bound_parents.order(:id).to_a
      result = { attempted: 0, delivered: 0, failed: 0 }
      return result if parents.empty?

      template_id = ENV.fetch(template_env_key, default_template_id)

      parents.each do |parent|
        openid = parent.wechat_openid.to_s.strip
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
            "[Notifications::ParentNotifier] #{context_label} failed for parent_id=#{parent.id}: #{e.message}"
          )
        end
      end

      result
    end
  end
end
