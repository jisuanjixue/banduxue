module Api
  module V1
    module Manager
      class StudentsController < BaseController
        # GET /api/v1/manager/students
        def index
          render json: Students::ManagerIndexQuery.call(
            campus_id: params[:campus_id],
            care_group_id: params[:care_group_id],
            school_class_id: params[:school_class_id],
            lifecycle_status: params[:lifecycle_status],
            expiring_soon: params[:expiring_soon]
          ), status: :ok
        end

        # POST /api/v1/manager/students
        def create
          attrs = student_params
          moderate_texts!(attrs[:full_name], attrs[:nickname])
          student = Student.create!(attrs)

          render json: { student: Students::Serializer.call(student) }, status: :created
        end

        # PATCH /api/v1/manager/students/:id
        def update
          student = Student.find(params[:id])
          attrs = student_params
          moderate_texts!(attrs[:full_name], attrs[:nickname])
          student.update!(attrs)

          render json: { student: Students::Serializer.call(student) }, status: :ok
        end

        # POST /api/v1/manager/students/:id/renew
        def renew
          student = Student.find(params[:id])
          target_date = Input::IsoDate.parse!(
            params[:care_expires_on],
            code: "validation_failed",
            message: "请提供有效的续期天数或托管到期日期"
          )
          extend_days = params[:extend_days].presence || 30

          student.renew!(extend_days: extend_days, target_date: target_date)

          render json: { student: Students::Serializer.call(student) }, status: :ok
        end

        # POST /api/v1/manager/students/:id/archive
        def archive
          student = Student.find(params[:id])
          student.archive!

          render json: { student: Students::Serializer.call(student) }, status: :ok
        end

        private

        def student_params
          params.permit(
            :campus_id,
            :school_class_id,
            :care_group_id,
            :full_name,
            :nickname,
            :grade,
            :care_expires_on
          )
        end
      end
    end
  end
end
