module Api
  module V1
    module Manager
      # Manager live operational supervision dashboard ("督办看板"):
      # store-wide / single-campus attendance KPIs, per-care-group report progress bars,
      # unsent-report防漏发 alerts (with direct proxy-send drawer trigger), and unread follow-up list.
      class SupervisionDashboardsController < BaseController
        # GET /api/v1/manager/supervision_dashboard
        def show
          payload = ::Manager::SupervisionDashboardQuery.call(
            access: current_access,
            campus_id: params[:campus_id],
            care_group_id: params[:care_group_id],
            date: params[:date],
            period_days: params[:period_days]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
