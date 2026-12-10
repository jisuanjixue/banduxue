module Api
  module V1
    module Parent
      # Bound-parent read-only HabitPoints balance, ledgers, and HonorBadge wall
      # (supports both in_care and expired students).
      class HabitPointsController < Api::V1::Parent::BaseController
        # GET /api/v1/parent/students/:student_id/habit_points
        def show
          payload = Incentives::HabitPointsService.parent_summary(
            access: current_access,
            student_id: params[:student_id]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
