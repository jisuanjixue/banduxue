module Api
  module V1
    module Manager
      class GuestLeadsController < BaseController
        # GET /api/v1/manager/guest_leads
        def index
          payload = Acquisition::GuestDiagnosisService.manager_index(
            access: current_access,
            referral_type: params[:referral_type].presence,
            diagnosed_only: params[:diagnosed_only]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
