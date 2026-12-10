module Api
  module V1
    module Parent
      # Single-round-trip composite read endpoint powering Parent Tab 1 ("今日学情").
      # Resolves attendance, sent DailyReport, first-read receipt, and expired-student
      # historical fallback server-side so the Mini Program stays a thin rendering layer.
      class DailyOverviewsController < Api::V1::Parent::BaseController
        # GET /api/v1/parent/students/:student_id/daily_overview
        def show
          payload = ::Parent::DailyOverviewQuery.call(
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
