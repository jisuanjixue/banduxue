module Api
  module V1
    module Staff
      # Thin HTTP adapter delegating Staff (Tutor / Manager) Spoiler-Free Socratic Guide Card
      # endpoints to `Mistakes::SocraticGuideService`.
      class MistakeGuideCardsController < Api::V1::Staff::BaseController
        # GET /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
        def show
          render json: Mistakes::SocraticGuideService.show_for_staff(
            access: current_access,
            student_id: params[:student_id],
            mistake_id: params[:mistake_id]
          ), status: :ok
        end

        # POST /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
        def create
          result = Mistakes::SocraticGuideService.generate_manual!(
            access: current_access,
            student_id: params[:student_id],
            mistake_id: params[:mistake_id]
          )
          render json: result.except(:created), status: result[:created] ? :created : :ok
        end

        # PATCH /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
        def update
          render json: Mistakes::SocraticGuideService.update_for_staff!(
            access: current_access,
            student_id: params[:student_id],
            mistake_id: params[:mistake_id],
            attributes: guide_card_params
          ), status: :ok
        end

        # POST /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card/retry
        def retry
          render json: Mistakes::SocraticGuideService.retry_for_staff!(
            access: current_access,
            student_id: params[:student_id],
            mistake_id: params[:mistake_id]
          ), status: :ok
        end

        private

        def guide_card_params
          params.permit(:step1_focus, :step2_hint, :step3_mini_check, :folded_answer)
        end
      end
    end
  end
end
