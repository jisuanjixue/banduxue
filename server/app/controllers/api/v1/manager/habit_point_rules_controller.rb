module Api
  module V1
    module Manager
      # Manager CRUD endpoints for Campus HabitPointRule quick tags.
      class HabitPointRulesController < Api::V1::Manager::BaseController
        before_action :authorize_campus_scope!

        # GET /api/v1/manager/campuses/:campus_id/habit_point_rules
        def index
          render json: Incentives::CampusConfigManager.list_rules(campus_id: params[:campus_id]), status: :ok
        end

        # POST /api/v1/manager/campuses/:campus_id/habit_point_rules
        def create
          payload = Incentives::CampusConfigManager.create_rule!(
            campus_id: params[:campus_id],
            actor: current_user,
            label: params[:label],
            points: params[:points],
            position: params.key?(:position) ? params[:position] : nil,
            active: params.key?(:active) ? params[:active] : true
          )
          render json: payload, status: :created
        end

        # PATCH /api/v1/manager/campuses/:campus_id/habit_point_rules/:id
        def update
          attrs = {}
          attrs[:label] = params[:label] if params.key?(:label)
          attrs[:points] = params[:points] if params.key?(:points)
          attrs[:active] = params[:active] if params.key?(:active)
          attrs[:position] = params[:position] if params.key?(:position)

          payload = Incentives::CampusConfigManager.update_rule!(
            campus_id: params[:campus_id],
            rule_id: params[:id],
            actor: current_user,
            attributes: attrs
          )
          render json: payload, status: :ok
        end

        # DELETE /api/v1/manager/campuses/:campus_id/habit_point_rules/:id
        def destroy
          payload = Incentives::CampusConfigManager.destroy_rule!(
            campus_id: params[:campus_id],
            rule_id: params[:id]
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
