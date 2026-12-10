module Api
  module V1
    module Manager
      class TrialPassesController < BaseController
        def index
          render json: Acquisition::TrialPassService.manager_index(
            access: current_access,
            status: params[:status],
            campus_id: params[:campus_id],
            query: params[:query].presence || params[:code].presence
          ), status: :ok
        end

        def redeem
          render json: Acquisition::TrialPassService.redeem!(
            access: current_access,
            actor: current_user,
            trial_pass_id: params[:id]
          ), status: :ok
        end

        def redeem_by_code
          render json: Acquisition::TrialPassService.redeem!(
            access: current_access,
            actor: current_user,
            code: params[:code]
          ), status: :ok
        end

        def convert
          render json: Acquisition::TrialPassService.convert!(
            access: current_access,
            actor: current_user,
            trial_pass_id: params[:id],
            reward_extend_days: params[:reward_extend_days],
            reward_habit_points: params[:reward_habit_points],
            reward_note: params[:reward_note]
          ), status: :ok
        end
      end
    end
  end
end
