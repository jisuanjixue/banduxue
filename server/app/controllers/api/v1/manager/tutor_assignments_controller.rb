module Api
  module V1
    module Manager
      # Thin HTTP adapter delegating Tutor whitelist management to `Organization::Directory`.
      class TutorAssignmentsController < BaseController
        # GET /api/v1/manager/tutor_assignments
        def index
          render json: Organization::Directory.list_tutor_assignments(
            access: current_access,
            campus_id: params[:campus_id]
          ), status: :ok
        end

        # POST /api/v1/manager/tutor_assignments
        def create
          render json: Organization::Directory.create_tutor_assignment!(
            access: current_access,
            attributes: assignment_params
          ), status: :created
        end

        # PATCH /api/v1/manager/tutor_assignments/:id
        def update
          render json: Organization::Directory.update_tutor_assignment!(
            access: current_access,
            assignment_id: params[:id],
            attributes: assignment_params
          ), status: :ok
        end

        private

        def assignment_params
          params.permit(:tutor_name, :phone_number, :campus_id, :care_group_id, :active)
        end
      end
    end
  end
end
