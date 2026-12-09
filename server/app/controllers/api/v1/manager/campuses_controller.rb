module Api
  module V1
    module Manager
      class CampusesController < BaseController
        # GET /api/v1/manager/campuses
        def index
          campuses = Campus.ordered.includes(:school_classes, :care_groups)
          render json: {
            campuses: campuses.map { |c| serialize_campus(c) }
          }, status: :ok
        end

        # POST /api/v1/manager/campuses
        def create
          attrs = campus_params
          moderate_texts!(attrs[:name], attrs[:address])
          campus = Campus.create!(attrs)

          render json: { campus: serialize_campus(campus) }, status: :created
        end

        # PATCH /api/v1/manager/campuses/:id
        def update
          campus = Campus.find(params[:id])
          attrs = campus_params
          moderate_texts!(attrs[:name], attrs[:address])
          campus.update!(attrs)

          render json: { campus: serialize_campus(campus) }, status: :ok
        end

        private

        def campus_params
          params.permit(:name, :address, :contact_phone, :status)
        end

        def serialize_campus(campus)
          {
            id: campus.id,
            name: campus.name,
            address: campus.address,
            contact_phone: campus.contact_phone,
            status: campus.status,
            status_label: campus.status == "open" ? "营业中" : "已暂停",
            school_class_count: campus.school_classes.size,
            care_group_count: campus.care_groups.size
          }
        end
      end
    end
  end
end
