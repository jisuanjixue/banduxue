module Api
  module V1
    module Manager
      # Shared role guard for all Manager-only organization and enrollment endpoints.
      # Error translation and text moderation live centrally on Api::V1::BaseController.
      class BaseController < Api::V1::BaseController
        before_action :authenticate_user!
        before_action :require_manager_role!

        private

        def require_manager_role!
          require_active_role!(User::MANAGER)
        end
      end
    end
  end
end
