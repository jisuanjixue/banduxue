module Api
  module V1
    module Manager
      # Manager CRUD endpoints for Campus HonorBadge milestone configurations.
      class HonorBadgesController < Api::V1::Manager::BaseController
        before_action :authorize_campus_scope!

        # GET /api/v1/manager/campuses/:campus_id/honor_badges
        def index
          render json: Incentives::CampusConfigManager.list_badges(campus_id: params[:campus_id]), status: :ok
        end

        # POST /api/v1/manager/campuses/:campus_id/honor_badges
        def create
          payload = Incentives::CampusConfigManager.create_badge!(
            campus_id: params[:campus_id],
            actor: current_user,
            name: params[:name],
            icon_key: params[:icon_key],
            required_total_points: params[:required_total_points],
            description: params[:description],
            position: params.key?(:position) ? params[:position] : nil,
            active: params.key?(:active) ? params[:active] : true
          )
          render json: payload, status: :created
        end

        # PATCH /api/v1/manager/campuses/:campus_id/honor_badges/:id
        def update
          attrs = {}
          attrs[:name] = params[:name] if params.key?(:name)
          attrs[:icon_key] = params[:icon_key] if params.key?(:icon_key)
          attrs[:required_total_points] = params[:required_total_points] if params.key?(:required_total_points)
          attrs[:description] = params[:description] if params.key?(:description)
          attrs[:active] = params[:active] if params.key?(:active)
          attrs[:position] = params[:position] if params.key?(:position)

          payload = Incentives::CampusConfigManager.update_badge!(
            campus_id: params[:campus_id],
            badge_id: params[:id],
            actor: current_user,
            attributes: attrs
          )
          render json: payload, status: :ok
        end

        # DELETE /api/v1/manager/campuses/:campus_id/honor_badges/:id
        def destroy
          payload = Incentives::CampusConfigManager.destroy_badge!(
            campus_id: params[:campus_id],
            badge_id: params[:id]
          )
          render json: payload, status: :ok
        end

        private

        def authorize_campus_scope!
          current_access.authorize_campus!(params[:campus_id])
        end
      end
    end
  end
end
