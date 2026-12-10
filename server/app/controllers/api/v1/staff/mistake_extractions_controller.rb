module Api
  module V1
    module Staff
      # Staff (Tutor / Manager) standalone mistake photo upload & AI retry endpoints.
      class MistakeExtractionsController < Api::V1::BaseController
        before_action :authenticate_user!
        before_action :require_staff_role!

        # POST /api/v1/staff/students/:student_id/mistake_extractions
        def create
          recorded_date = Input::IsoDate.parse!(
            params[:recorded_date] || params[:date],
            default: Date.current,
            message: "错题采集日期格式无效，请使用 YYYY-MM-DD 格式"
          )
          payload = Mistakes::Extractor.upload_and_enqueue!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            uploaded_file: params[:file],
            recorded_date: recorded_date
          )
          render json: payload, status: :created
        end

        # POST /api/v1/staff/students/:student_id/mistake_extractions/:id/retry
        def retry
          payload = Mistakes::Extractor.retry!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            extraction_id: params[:id]
          )
          render json: payload, status: :ok
        end

        private

        def require_staff_role!
          require_active_role!(User::MANAGER, User::TUTOR)
        end
      end
    end
  end
end
