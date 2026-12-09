module Api
  module V1
    module Manager
      class CampusesController < BaseController
        # GET /api/v1/manager/campuses
        def index
          campuses = Campus.ordered.includes(:school_classes, :care_groups)
          render json: {
            campuses: campuses.map { |c| Organization::Serializers.campus(c) }
          }, status: :ok
        end

        # POST /api/v1/manager/campuses
        def create
          attrs = campus_params
          moderate_texts!(attrs[:name], attrs[:address], attrs[:contact_phone])
          campus = Campus.create!(attrs)

          render json: { campus: Organization::Serializers.campus(campus) }, status: :created
        end

        # PATCH /api/v1/manager/campuses/:id
        def update
          campus = Campus.find(params[:id])
          attrs = campus_params
          moderate_texts!(attrs[:name], attrs[:address], attrs[:contact_phone])
          campus.update!(attrs)

          render json: { campus: Organization::Serializers.campus(campus) }, status: :ok
        end

        private

        def campus_params
          params.permit(:name, :address, :contact_phone, :status)
        end
      end
    end
  end
end
