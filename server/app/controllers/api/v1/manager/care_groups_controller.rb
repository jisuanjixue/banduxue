module Api
  module V1
    module Manager
      class CareGroupsController < BaseController
        # GET /api/v1/manager/campuses/:campus_id/care_groups
        def index
          campus = Campus.find(params[:campus_id])
          groups = campus.care_groups.includes(:lead_tutor_user).ordered

          render json: {
            care_groups: groups.map { |g| serialize_care_group(g) }
          }, status: :ok
        end

        # POST /api/v1/manager/campuses/:campus_id/care_groups
        def create
          campus = Campus.find(params[:campus_id])
          attrs = care_group_params
          moderate_texts!(attrs[:name], attrs[:grade_band_description])
          care_group = campus.care_groups.create!(attrs)

          render json: { care_group: serialize_care_group(care_group) }, status: :created
        end

        # PATCH /api/v1/manager/care_groups/:id
        def update
          care_group = CareGroup.find(params[:id])
          attrs = care_group_params
          moderate_texts!(attrs[:name], attrs[:grade_band_description])
          care_group.update!(attrs)

          render json: { care_group: serialize_care_group(care_group) }, status: :ok
        end

        private

        def care_group_params
          params.permit(:name, :grade_band_description, :lead_tutor_user_id)
        end

        def serialize_care_group(care_group)
          lead = care_group.lead_tutor_user
          {
            id: care_group.id,
            campus_id: care_group.campus_id,
            name: care_group.name,
            grade_band_description: care_group.grade_band_description,
            lead_tutor_user_id: care_group.lead_tutor_user_id,
            lead_tutor_name: lead&.display_label,
            lead_tutor_phone: lead&.masked_phone
          }
        end
      end
    end
  end
end
