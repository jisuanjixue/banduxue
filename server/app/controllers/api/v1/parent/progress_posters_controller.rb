module Api
  module V1
    module Parent
      class ProgressPostersController < BaseController
        def show
          render json: Acquisition::ProgressPosterService.build_payload!(
            access: current_access,
            parent_user: current_user,
            student_id: params[:student_id],
            theme: params[:theme],
            daily_report_id: params[:daily_report_id],
            growth_report_id: params[:growth_report_id],
            student_badge_id: params[:student_badge_id]
          ), status: :ok
        end
      end
    end
  end
end
