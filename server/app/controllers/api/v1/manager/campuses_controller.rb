module Api
  module V1
    module Manager
      # Thin HTTP adapter delegating Campus management to `Organization::Directory`.
      class CampusesController < BaseController
        # GET /api/v1/manager/campuses
        def index
          render json: Organization::Directory.list_campuses(access: current_access), status: :ok
        end

        # POST /api/v1/manager/campuses
        def create
          render json: Organization::Directory.create_campus!(
            access: current_access,
            attributes: campus_params
          ), status: :created
        end

        # PATCH /api/v1/manager/campuses/:id
        def update
          render json: Organization::Directory.update_campus!(
            access: current_access,
            campus_id: params[:id],
            attributes: campus_params
          ), status: :ok
        end

        private

        def campus_params
          params.permit(:name, :address, :contact_phone, :status)
        end
      end
    end
  end
end
