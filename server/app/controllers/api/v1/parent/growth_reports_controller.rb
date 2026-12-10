module Api
  module V1
    module Parent
      # Bound-parent read-only GrowthReport views (strictly `sent` reports only;
      # supports both in_care and expired students with warm read-only retention).
      class GrowthReportsController < Api::V1::Parent::BaseController
        # GET /api/v1/parent/students/:student_id/growth_reports
        def index
          payload = GrowthReports::Publishing.parent_index(
            access: current_access,
            student_id: params[:student_id]
          )
          render json: payload, status: :ok
        end

        # GET /api/v1/parent/students/:student_id/growth_reports/:id
        def show
          payload = GrowthReports::Publishing.parent_show(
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
