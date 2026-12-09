module Api
  module V1
    module Tutor
      # Base guard for all Tutor-perspective APIs, matching Manager::BaseController
      # and Parent::BaseController so role verification happens once per namespace.
      class BaseController < Api::V1::BaseController
        before_action :authenticate_user!
        before_action :require_tutor_role!

        private

        def require_tutor_role!
          require_active_role!(User::TUTOR)
        end
      end
    end
  end
end
