module Api
  module V1
    module Manager
      class StudentsController < BaseController
        # GET /api/v1/manager/students
        def index
          render json: Students::ManagerIndexQuery.call(
            access: current_access,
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
          current_access.authorize_campus!(attrs[:campus_id]) if attrs[:campus_id].present?
          current_access.authorize_care_group!(attrs[:care_group_id]) if attrs[:care_group_id].present?
          current_access.authorize_school_class!(attrs[:school_class_id]) if attrs[:school_class_id].present?
          moderate_texts!(attrs[:full_name], attrs[:nickname])
          student = Student.create!(attrs)

          render json: { student: Students::Serializer.call(student) }, status: :created
        end

        # PATCH /api/v1/manager/students/:id
        def update
          student = current_access.load_staff_student!(params[:id])
          attrs = student_params
          moderate_texts!(attrs[:full_name], attrs[:nickname])

          target_campus_id = attrs[:campus_id].present? ? attrs[:campus_id].to_i : student.campus_id
          if target_campus_id != student.campus_id
            result = Students::TransferService.transfer!(
              access: current_access,
              actor: current_user,
              student_id: student.id,
              target_campus_id: target_campus_id,
              target_school_class_id: attrs[:school_class_id] || params[:target_school_class_id],
              target_care_group_id: attrs[:care_group_id] || params[:target_care_group_id],
              reason: params[:reason],
              extra_student_attrs: attrs.except(:campus_id, :school_class_id, :care_group_id)
            )
            render json: result, status: :ok
          else
            current_access.authorize_care_group!(attrs[:care_group_id]) if attrs[:care_group_id].present?
            current_access.authorize_school_class!(attrs[:school_class_id]) if attrs[:school_class_id].present?
            student.update!(attrs)
            render json: { student: Students::Serializer.call(student) }, status: :ok
          end
        end

        # POST /api/v1/manager/students/:id/renew
        def renew
          student = current_access.load_staff_student!(params[:id])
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
          student = current_access.load_staff_student!(params[:id])
          student.archive!

          render json: { student: Students::Serializer.call(student) }, status: :ok
        end

        # POST /api/v1/manager/students/:id/transfer
        def transfer
          payload = Students::TransferService.transfer!(
            access: current_access,
            actor: current_user,
            student_id: params[:id],
            target_campus_id: params[:target_campus_id] || params[:campus_id],
            target_school_class_id: params[:target_school_class_id] || params[:school_class_id],
            target_care_group_id: params[:target_care_group_id] || params[:care_group_id],
            reason: params[:reason]
          )
          render json: payload, status: :ok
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
