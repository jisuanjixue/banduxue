module Api
  module V1
    module Parent
      # Bound-parent read-only Mistake Book (supports both in_care and expired students).
      class MistakesController < Api::V1::Parent::BaseController
        # GET /api/v1/parent/students/:student_id/mistakes
        def index
          payload = Mistakes::Book.parent_index(
            access: current_access,
            student_id: params[:student_id],
            subject: params[:subject],
            status: params[:status],
            knowledge_tag: params[:knowledge_tag]
          )
          render json: payload, status: :ok
        end

        # GET /api/v1/parent/students/:student_id/mistakes/:id
        def show
          payload = Mistakes::Book.parent_show(
            access: current_access,
            student_id: params[:student_id],
            mistake_id: params[:id]
          )
          render json: payload, status: :ok
        end

        # GET /api/v1/parent/students/:student_id/mistakes/:id/guide_card
        def guide_card
          payload = Mistakes::SocraticGuideService.show_for_parent(
            access: current_access,
            student_id: params[:student_id],
            mistake_id: params[:id]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
