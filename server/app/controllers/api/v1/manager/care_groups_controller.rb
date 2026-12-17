module Api
  module V1
    module Manager
      class CareGroupsController < BaseController
        # GET /api/v1/manager/campuses/:campus_id/care_groups
        def index
          current_access.authorize_campus!(params[:campus_id])
          campus = Campus.find(params[:campus_id])
          groups = campus.care_groups.includes(:lead_tutor_user).ordered

          render json: {
            care_groups: groups.map { |g| Organization::Serializers.care_group(g) }
          }, status: :ok
        end

        # POST /api/v1/manager/campuses/:campus_id/care_groups
        def create
          current_access.authorize_campus!(params[:campus_id])
          campus = Campus.find(params[:campus_id])
          attrs = care_group_params
          moderate_texts!(attrs[:name], attrs[:grade_band_description])
          care_group = campus.care_groups.create!(attrs)

          render json: { care_group: Organization::Serializers.care_group(care_group) }, status: :created
        end

        # PATCH /api/v1/manager/care_groups/:id
        def update
          care_group = current_access.authorize_care_group!(params[:id])
          attrs = care_group_params
          moderate_texts!(attrs[:name], attrs[:grade_band_description])
          care_group.update!(attrs)

          render json: { care_group: Organization::Serializers.care_group(care_group) }, status: :ok
        end

        private

        def care_group_params
          permitted = params.permit(:name, :grade_band_description, :lead_tutor_user_id)
          if permitted.key?(:lead_tutor_user_id) && permitted[:lead_tutor_user_id].blank?
            permitted[:lead_tutor_user_id] = nil
          end
          permitted
        end
      end
    end
  end
end
