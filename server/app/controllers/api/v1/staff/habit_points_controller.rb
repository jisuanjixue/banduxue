module Api
  module V1
    module Staff
      # Staff (Tutor / Manager) student HabitPoints summary & offline physical reward redemption endpoints.
      class HabitPointsController < Api::V1::Staff::BaseController
        # GET /api/v1/staff/students/:student_id/habit_points
        def show
          payload = Incentives::HabitPointsService.staff_summary(
            access: current_access,
            student_id: params[:student_id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/habit_points/redeem
        def redeem
          payload = Incentives::HabitPointsService.redeem_offline!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            points: params[:points],
            reward_name: params[:reward_name]
          )
          render json: payload, status: :created
        end
      end
    end
  end
end
