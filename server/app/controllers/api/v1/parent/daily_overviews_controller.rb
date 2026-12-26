module Api
  module V1
    module Parent
      # Single-round-trip composite read endpoint powering Parent Tab 1 ("今日学情").
      # Delegates directly to DailyReports::ParentEngagement.daily_overview so attendance,
      # sent DailyReport, first-read receipt, and historical fallback stay in one seam.
      class DailyOverviewsController < Api::V1::Parent::BaseController
        # GET /api/v1/parent/students/:student_id/daily_overview
        def show
          payload = DailyReports::ParentEngagement.daily_overview(
            access: current_access,
            student_id: params[:student_id],
            date: params[:date].presence
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
