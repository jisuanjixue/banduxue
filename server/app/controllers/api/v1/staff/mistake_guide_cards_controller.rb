module Api
  module V1
    module Staff
      # Staff (Tutor / Manager) Spoiler-Free Socratic Guide Card endpoints:
      # preview status & content, trigger manual generation, edit 3-step hints, and async retry.
      class MistakeGuideCardsController < Api::V1::Staff::BaseController
        # GET /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
        def show
          payload = Mistakes::SocraticGuideService.show_for_staff(
            access: current_access,
            student_id: params[:student_id],
            mistake_id: params[:mistake_id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
        def create
          result = Mistakes::SocraticGuideService.generate_manual!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            mistake_id: params[:mistake_id]
          )
          status = result[:created] ? :created : :ok
          render json: result.except(:created), status: status
        end

        # PATCH /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card
        def update
          attrs = {}
          attrs[:step1_focus] = params[:step1_focus] if params.key?(:step1_focus)
          attrs[:step2_hint] = params[:step2_hint] if params.key?(:step2_hint)
          attrs[:step3_mini_check] = params[:step3_mini_check] if params.key?(:step3_mini_check)
          attrs[:folded_answer] = params[:folded_answer] if params.key?(:folded_answer)

          payload = Mistakes::SocraticGuideService.update_for_staff!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            mistake_id: params[:mistake_id],
            attributes: attrs
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/mistakes/:mistake_id/guide_card/retry
        def retry
          payload = Mistakes::SocraticGuideService.retry_for_staff!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            mistake_id: params[:mistake_id]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
