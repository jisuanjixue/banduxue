module Api
  module V1
    module Staff
      # Staff (Tutor / Manager) Spaced Review Queue query endpoint bounded by Access::Scope.
      class ReviewQueueController < Api::V1::Staff::BaseController
        # GET /api/v1/staff/review_queue
        def index
          target_date = Input::IsoDate.parse!(
            params[:date],
            default: Date.current,
            message: "复测队列查询日期格式无效，请使用 YYYY-MM-DD 格式"
          )

          payload = Mistakes::ReviewQueueService.queue_for(
            access: current_access,
            campus_id: params[:campus_id].presence,
            care_group_id: params[:care_group_id].presence,
            student_id: params[:student_id].presence,
            subject: params[:subject].presence,
            date: target_date,
            overdue_only: params[:overdue_only]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
