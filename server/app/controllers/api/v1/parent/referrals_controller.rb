module Api
  module V1
    module Parent
      class ReferralsController < BaseController
        def index
          render json: Acquisition::TrialPassService.parent_referrals(
            access: current_access,
            parent_user: current_user,
            student_id: params[:student_id]
          ), status: :ok
        end
      end
    end
  end
end
