module Api
  module V1
    module Manager
      # Thin HTTP adapter delegating CareGroup management to `Organization::Directory`.
      class CareGroupsController < BaseController
        # GET /api/v1/manager/campuses/:campus_id/care_groups
        def index
          render json: Organization::Directory.list_care_groups(
            access: current_access,
            campus_id: params[:campus_id]
          ), status: :ok
        end

        # POST /api/v1/manager/campuses/:campus_id/care_groups
        def create
          render json: Organization::Directory.create_care_group!(
            access: current_access,
            campus_id: params[:campus_id],
            attributes: care_group_params
          ), status: :created
        end

        # PATCH /api/v1/manager/care_groups/:id
        def update
          render json: Organization::Directory.update_care_group!(
            access: current_access,
            care_group_id: params[:id],
            attributes: care_group_params
          ), status: :ok
        end

        private

        def care_group_params
          params.permit(:name, :grade_band_description, :lead_tutor_user_id)
        end
      end
    end
  end
end
