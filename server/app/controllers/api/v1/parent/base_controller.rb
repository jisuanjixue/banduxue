module Api
  module V1
    module Parent
      # Base guard for all Parent-perspective APIs.
      # Strictly requires active `parent` role and delegates student-binding
      # authorization to Access::Scope (preventing cross-family leaks).
      class BaseController < Api::V1::BaseController
        before_action :authenticate_user!
        before_action :require_parent_role!

        private

        def require_parent_role!
          require_active_role!(User::PARENT)
        end

        def find_bound_student_and_binding!(student_id)
          current_access.authorize_parent_student_binding!(student_id)
        end
      end
    end
  end
end
