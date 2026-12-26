module Api
  module V1
    module Manager
      # Thin HTTP adapter delegating SchoolClass management to `Organization::Directory`.
      class SchoolClassesController < BaseController
        # GET /api/v1/manager/campuses/:campus_id/school_classes
        def index
          render json: Organization::Directory.list_school_classes(
            access: current_access,
            campus_id: params[:campus_id]
          ), status: :ok
        end

        # POST /api/v1/manager/campuses/:campus_id/school_classes
        def create
          render json: Organization::Directory.create_school_class!(
            access: current_access,
            campus_id: params[:campus_id],
            attributes: school_class_params
          ), status: :created
        end

        # PATCH /api/v1/manager/school_classes/:id
        def update
          render json: Organization::Directory.update_school_class!(
            access: current_access,
            school_class_id: params[:id],
            attributes: school_class_params
          ), status: :ok
        end

        private

        def school_class_params
          params.permit(:school_name, :grade, :class_number)
        end
      end
    end
  end
end
