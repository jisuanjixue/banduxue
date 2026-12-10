module Api
  module V1
    module Staff
      # Staff (Tutor / Manager) GrowthReport draft generation, handwriting sample swapping,
      # AI retry/fallback template, and human-in-the-loop confirm_send endpoints.
      class GrowthReportsController < Api::V1::Staff::BaseController
        # GET /api/v1/staff/students/:student_id/growth_reports
        def index
          payload = GrowthReports::Publishing.staff_index(
            access: current_access,
            student_id: params[:student_id]
          )
          render json: payload, status: :ok
        end

        # GET /api/v1/staff/students/:student_id/growth_reports/:id
        def show
          payload = GrowthReports::Publishing.staff_show(
            access: current_access,
            student_id: params[:student_id],
            report_id: params[:id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/growth_reports
        def create
          ref_date = parse_optional_date(params[:reference_date] || params[:date]) || Date.current
          start_on = parse_optional_date(params[:period_start_on])
          end_on = parse_optional_date(params[:period_end_on])

          payload = GrowthReports::Publishing.generate_draft!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            period_type: params[:period_type].presence || GrowthReport::PERIOD_WEEKLY,
            reference_date: ref_date,
            period_start_on: start_on,
            period_end_on: end_on
          )
          render json: payload, status: :created
        end

        # PATCH /api/v1/staff/students/:student_id/growth_reports/:id
        def update
          payload = GrowthReports::Publishing.update_draft!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_id: params[:id],
            attributes: draft_attributes
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/growth_reports/:id/retry
        def retry
          payload = GrowthReports::Publishing.retry_ai!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_id: params[:id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/growth_reports/:id/apply_template
        def apply_template
          payload = GrowthReports::Publishing.apply_standard_template!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_id: params[:id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/growth_reports/:id/confirm_send
        def confirm_send
          payload = GrowthReports::Publishing.confirm_send!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_id: params[:id],
            attributes: draft_attributes
          )
          render json: payload, status: :ok
        end

        private

        def draft_attributes
          attrs = {}
          attrs[:ai_summary] = params[:ai_summary] if params.key?(:ai_summary)
          attrs[:ai_advice] = params[:ai_advice] if params.key?(:ai_advice)
          attrs[:early_handwriting_photo_id] = params[:early_handwriting_photo_id] if params.key?(:early_handwriting_photo_id)
          attrs[:latest_handwriting_photo_id] = params[:latest_handwriting_photo_id] if params.key?(:latest_handwriting_photo_id)
          attrs
        end

        def parse_optional_date(raw)
          return nil if raw.blank?

          Input::IsoDate.parse!(raw, default: Date.current, message: "成长报告日期格式无效，请使用 YYYY-MM-DD 格式")
        end
      end
    end
  end
end
