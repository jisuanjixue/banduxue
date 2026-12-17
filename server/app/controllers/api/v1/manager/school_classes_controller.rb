module Api
  module V1
    module Manager
      class SchoolClassesController < BaseController
        # GET /api/v1/manager/campuses/:campus_id/school_classes
        def index
          current_access.authorize_campus!(params[:campus_id])
          campus = Campus.find(params[:campus_id])
          classes = campus.school_classes.ordered

          render json: {
            school_classes: classes.map { |sc| Organization::Serializers.school_class(sc) }
          }, status: :ok
        end

        # POST /api/v1/manager/campuses/:campus_id/school_classes
        def create
          current_access.authorize_campus!(params[:campus_id])
          campus = Campus.find(params[:campus_id])
          attrs = school_class_params
          moderate_texts!(attrs[:school_name])
          school_class = campus.school_classes.create!(attrs)

          render json: { school_class: Organization::Serializers.school_class(school_class) }, status: :created
        end

        # PATCH /api/v1/manager/school_classes/:id
        def update
          school_class = current_access.authorize_school_class!(params[:id])
          attrs = school_class_params
          moderate_texts!(attrs[:school_name])
          school_class.update!(attrs)

          render json: { school_class: Organization::Serializers.school_class(school_class) }, status: :ok
        end

        private

        def school_class_params
          params.permit(:school_name, :grade, :class_number)
        end
      end
    end
  end
end
