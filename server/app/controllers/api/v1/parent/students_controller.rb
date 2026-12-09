module Api
  module V1
    module Parent
      class StudentsController < BaseController
        # GET /api/v1/parent/students
        def index
          Student.refresh_expired_statuses!
          today = Date.current

          bindings = current_user.parent_student_bindings
            .includes(student: [ :campus, :school_class, :care_group, :parent_student_bindings ])
            .order(id: :asc)

          render json: {
            students: bindings.map { |b| Family::Serializers.parent_student(b.student, b, today: today) }
          }, status: :ok
        end

        # GET /api/v1/parent/students/:id
        def show
          Student.refresh_expired_statuses!
          student, binding_record = find_bound_student_and_binding!(params[:id])
          return if performed?

          render json: {
            student: Family::Serializers.parent_student(student, binding_record)
          }, status: :ok
        end
      end
    end
  end
end
