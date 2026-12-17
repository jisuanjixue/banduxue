module Api
  module V1
    module Staff
      # Staff (Tutor / Manager) PracticeSheet generation, status polling, private A4 PDF download metadata,
      # retry, and atomic batch mastery endpoints.
      class PracticeSheetsController < Api::V1::Staff::BaseController
        # GET /api/v1/staff/students/:student_id/practice_sheets
        def index
          payload = PracticeSheets::Generator.index(
            access: current_access,
            student_id: params[:student_id]
          )
          render json: payload, status: :ok
        end

        # GET /api/v1/staff/students/:student_id/practice_sheets/:id
        def show
          payload = PracticeSheets::Generator.show(
            access: current_access,
            student_id: params[:student_id],
            sheet_id: params[:id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/practice_sheets
        def create
          practice_date = Input::IsoDate.parse!(
            params[:practice_date] || params[:date],
            default: Date.current,
            message: "巩固练习卷日期格式无效，请使用 YYYY-MM-DD 格式"
          )
          use_review_queue_defaults = ActiveModel::Type::Boolean.new.cast(params[:use_review_queue_defaults]) == true

          payload = PracticeSheets::Generator.create_and_enqueue!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            mistake_ids: params[:mistake_ids],
            question_count: params[:question_count],
            practice_date: practice_date,
            use_review_queue_defaults: use_review_queue_defaults
          )
          render json: payload, status: :created
        end

        # POST /api/v1/staff/students/:student_id/practice_sheets/:id/retry
        def retry
          payload = PracticeSheets::Generator.retry!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            sheet_id: params[:id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/practice_sheets/:id/batch_master
        def batch_master
          payload = PracticeSheets::Generator.batch_master!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            sheet_id: params[:id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/practice_sheets/:id/settle_reviews
        def settle_reviews
          review_date = Input::IsoDate.parse!(
            params[:review_date] || params[:date],
            default: Date.current,
            message: "复测结算日期格式无效，请使用 YYYY-MM-DD 格式"
          )

          payload = Mistakes::ReviewQueueService.settle_practice_sheet!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            sheet_id: params[:id],
            failed_mistake_ids: params[:failed_mistake_ids],
            idempotency_key: params[:idempotency_key],
            mistake_ids: params.key?(:mistake_ids) ? params[:mistake_ids] : nil,
            today: review_date
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/practice_sheets/:id/confirm_publish
        def confirm_publish
          payload = PracticeSheets::Generator.confirm_publish!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            sheet_id: params[:id],
            guide_card_mistake_ids: params.key?(:guide_card_mistake_ids) ? params[:guide_card_mistake_ids] : nil,
            guide_card_edits: params.key?(:guide_card_edits) ? params[:guide_card_edits] : nil
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
