module Api
  module V1
    module Guest
      class DiagnosesController < BaseController
        before_action :authenticate_user_if_present, only: [ :landing ]
        before_action :authenticate_user!, except: [ :landing ]
        before_action :require_guest_role!, except: [ :landing ]

        # GET /api/v1/guest/landing
        # Publicly accessible so external visitors land directly on the Variant A Guest page
        # with referrer endorsement before phone authorization; enriches with quota/history when signed in.
        def landing
          payload = Acquisition::GuestDiagnosisService.landing(
            user: current_user && current_active_role == User::GUEST ? current_user : nil,
            **referral_params
          )
          render json: payload, status: :ok
        end

        # GET /api/v1/guest/diagnoses
        def index
          render json: Acquisition::GuestDiagnosisService.guest_index(user: current_user), status: :ok
        end

        # GET /api/v1/guest/diagnoses/:id
        def show
          render json: Acquisition::GuestDiagnosisService.guest_show(
            user: current_user,
            diagnosis_id: params[:id]
          ), status: :ok
        end

        # POST /api/v1/guest/diagnoses
        def create
          payload = Acquisition::GuestDiagnosisService.submit_diagnosis!(
            user: current_user,
            access: current_access,
            uploaded_file: params[:file],
            child_grade: params[:child_grade].presence,
            **referral_params
          )
          render json: payload, status: :created
        end

        private

        def authenticate_user_if_present
          token = extract_bearer_token
          return if token.blank?

          @current_session = UserSession.authenticate(token)
          @current_user = @current_session&.user
        end

        def require_guest_role!
          require_active_role!(User::GUEST)
        end

        def referral_params
          {
            referral_code: params[:referral_code].presence || params[:ref].presence,
            scene: params[:scene].presence,
            referrer_parent_id: params[:referrer_parent_id].presence,
            referrer_student_id: params[:referrer_student_id].presence
          }
        end
      end
    end
  end
end
