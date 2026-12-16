module Api
  module V1
    module Staff
      # Staff (Tutor / Manager) student Mistake Book index, manual entry, editing, and status flow.
      class MistakesController < Api::V1::Staff::BaseController
        # GET /api/v1/staff/students/:student_id/mistakes
        def index
          target_date = Input::IsoDate.parse!(
            params[:date],
            default: Date.current,
            message: "日期格式无效，请使用 YYYY-MM-DD 格式"
          )

          payload = Mistakes::Book.staff_index(
            access: current_access,
            student_id: params[:student_id],
            subject: params[:subject],
            status: params[:status],
            knowledge_tag: params[:knowledge_tag],
            date: target_date
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/mistakes
        def create
          recorded_date =
            if params[:recorded_date].present?
              Input::IsoDate.parse!(
                params[:recorded_date],
                default: Date.current,
                message: "错题采集日期格式无效，请使用 YYYY-MM-DD 格式"
              )
            end

          payload = Mistakes::Book.create_manual!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            subject: params[:subject],
            question_summary: params[:question_summary],
            knowledge_tags: params[:knowledge_tags],
            cause_diagnosis: params[:cause_diagnosis],
            recorded_date: recorded_date,
            mistake_extraction_id: params[:mistake_extraction_id].presence,
            source_media_asset_id: params[:source_media_asset_id].presence
          )
          render json: payload, status: :created
        end

        # PATCH /api/v1/staff/students/:student_id/mistakes/:id
        def update
          attrs = {}
          attrs[:subject] = params[:subject] if params.key?(:subject)
          attrs[:question_summary] = params[:question_summary] if params.key?(:question_summary)
          attrs[:knowledge_tags] = params[:knowledge_tags] if params.key?(:knowledge_tags)
          attrs[:cause_diagnosis] = params[:cause_diagnosis] if params.key?(:cause_diagnosis)
          attrs[:status] = params[:status] if params.key?(:status)

          payload = Mistakes::Book.update!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            mistake_id: params[:id],
            attributes: attrs
          )
          render json: payload, status: :ok
        end

        # PATCH /api/v1/staff/students/:student_id/mistakes/:id/status
        def update_status
          payload = Mistakes::Book.update_status!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            mistake_id: params[:id],
            status: params[:status]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/mistakes/:id/review
        def review
          review_date = Input::IsoDate.parse!(
            params[:review_date] || params[:date],
            default: Date.current,
            message: "复测日期格式无效，请使用 YYYY-MM-DD 格式"
          )

          payload = Mistakes::ReviewQueueService.record_manual_review!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            mistake_id: params[:id],
            outcome: params[:outcome],
            today: review_date
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
