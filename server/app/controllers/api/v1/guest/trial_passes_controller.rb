module Api
  module V1
    module Guest
      class TrialPassesController < BaseController
        before_action :authenticate_user!
        before_action :require_guest_role!

        def index
          render json: Acquisition::TrialPassService.guest_index(user: current_user), status: :ok
        end

        def create
          payload = Acquisition::TrialPassService.claim!(
            user: current_user,
            child_nickname: params[:child_nickname],
            school_name: params[:school_name],
            grade: params[:grade],
            campus_id: params[:campus_id],
            planned_visit_date: params[:planned_visit_date],
            referral_code: params[:referral_code].presence || params[:ref].presence,
            scene: params[:scene],
            referrer_parent_id: params[:referrer_parent_id],
            referrer_student_id: params[:referrer_student_id]
          )
          render json: payload, status: :created
        end

        private

        def require_guest_role!
          require_active_role!(User::GUEST)
        end
      end
    end
  end
end
