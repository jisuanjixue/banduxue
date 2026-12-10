module Api
  module V1
    module Staff
      # Shared base controller enforcing active Staff (Manager or Tutor) role perspective.
      class BaseController < Api::V1::BaseController
        before_action :authenticate_user!
        before_action :require_staff_role!

        private

        def require_staff_role!
          require_active_role!(User::MANAGER, User::TUTOR)
        end
      end
    end
  end
end
