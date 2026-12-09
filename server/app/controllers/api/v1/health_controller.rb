module Api
  module V1
    class HealthController < ApplicationController
      # Public health endpoint verifying PostgreSQL connectivity, private object storage posture,
      # and the active WechatGateway adapter mode.
      def show
        ActiveRecord::Base.connection.execute("SELECT 1")

        render json: {
          status: "ok",
          service: "banduxue-api",
          database: "ok",
          storage_public: ActiveStorage::Blob.service.public?,
          wechat_adapter: WechatGateway.adapter_name,
          ai_adapter: AiGateway.adapter_name,
          ai_timeout_seconds: AiGateway.timeout_seconds
        }, status: :ok
      end
    end
  end
end
