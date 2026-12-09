module Api
  module V1
    module Parent
      # Base guard for all Parent-perspective APIs.
      # Strictly requires active `parent` role and verifies a ParentStudentBinding
      # exists before exposing any student data (preventing cross-family leaks).
      class BaseController < Api::V1::BaseController
        before_action :authenticate_user!
        before_action :require_parent_role!

        private

        def require_parent_role!
          require_active_role!(User::PARENT)
        end

        def find_bound_student_and_binding!(student_id)
          binding_record = current_user.parent_student_bindings
            .includes(student: [ :campus, :school_class, :care_group, :parent_student_bindings ])
            .find_by(student_id: student_id)

          if binding_record.nil?
            render_error(
              code: "student_access_denied",
              message: "当前家长账号未绑定该学员，无权查看其档案",
              status: :forbidden
            )
            return nil
          end

          [ binding_record.student, binding_record ]
        end
      end
    end
  end
end
