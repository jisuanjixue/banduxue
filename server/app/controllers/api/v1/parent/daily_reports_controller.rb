module Api
  module V1
    module Parent
      # Bound-parent read-only DailyReport endpoints.
      # Strictly exposes ONLY `sent` reports (including historical reports for expired students).
      class DailyReportsController < Api::V1::Parent::BaseController
        # GET /api/v1/parent/students/:student_id/daily_reports
        def index
          payload = DailyReports::Manager.parent_index(
            access: current_access,
            student_id: params[:student_id],
            date: params[:date].presence
          )
          render json: payload, status: :ok
        end

        # GET /api/v1/parent/students/:student_id/daily_reports/:id
        def show
          payload = DailyReports::Manager.parent_show(
            access: current_access,
            student_id: params[:student_id],
            report_id: params[:id]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
