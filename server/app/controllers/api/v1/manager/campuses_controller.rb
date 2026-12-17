module Api
  module V1
    module Manager
      class CampusesController < BaseController
        # GET /api/v1/manager/campuses
        def index
          campuses = current_access.campuses.includes(:school_classes, :care_groups)
          render json: {
            campuses: campuses.map { |c| Organization::Serializers.campus(c) }
          }, status: :ok
        end

        # POST /api/v1/manager/campuses
        def create
          unless current_access.brand_owner?
            raise Access::DeniedError.new(
              code: "forbidden_role",
              message: "仅品牌负责人可新建直营校区"
            )
          end

          attrs = campus_params
          moderate_texts!(attrs[:name], attrs[:address], attrs[:contact_phone])
          campus = Campus.create!(attrs)

          render json: { campus: Organization::Serializers.campus(campus) }, status: :created
        end

        # PATCH /api/v1/manager/campuses/:id
        def update
          current_access.authorize_campus!(params[:id], message: "当前店长无权修改未授权校区信息")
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
