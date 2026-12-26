module Api
  module V1
    module Manager
      # Thin HTTP adapter delegating Student roster queries and lifecycle writes
      # (enrollment, profile update / auto-transfer, renewal, archival, transfer)
      # to the single deep module `Students::Roster`.
      class StudentsController < BaseController
        # GET /api/v1/manager/students
        def index
          render json: Students::Roster.manager_index(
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
          render json: Students::Roster.create!(
            access: current_access,
            attributes: student_params
          ), status: :created
        end

        # PATCH /api/v1/manager/students/:id
        def update
          render json: Students::Roster.update!(
            access: current_access,
            student_id: params[:id],
            attributes: student_params,
            target_school_class_id: params[:target_school_class_id],
            target_care_group_id: params[:target_care_group_id],
            reason: params[:reason]
          ), status: :ok
        end

        # POST /api/v1/manager/students/:id/renew
        def renew
          render json: Students::Roster.renew!(
            access: current_access,
            student_id: params[:id],
            extend_days: params[:extend_days],
            care_expires_on: params[:care_expires_on]
          ), status: :ok
        end

        # POST /api/v1/manager/students/:id/archive
        def archive
          render json: Students::Roster.archive!(
            access: current_access,
            student_id: params[:id]
          ), status: :ok
        end

        # POST /api/v1/manager/students/:id/transfer
        def transfer
          render json: Students::Roster.transfer!(
            access: current_access,
            student_id: params[:id],
            target_campus_id: params[:target_campus_id] || params[:campus_id],
            target_school_class_id: params[:target_school_class_id] || params[:school_class_id],
            target_care_group_id: params[:target_care_group_id] || params[:care_group_id],
            reason: params[:reason]
          ), status: :ok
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
