module Api
  module V1
    module Staff
      # Staff (Tutor or Manager) DailyReport 30-second capture, AI generation, fallback template,
      # manual review, and explicit human-in-the-loop confirm_send endpoints.
      class DailyReportsController < Api::V1::BaseController
        before_action :authenticate_user!
        before_action :require_staff_role!

        # GET /api/v1/staff/students/:student_id/daily_report
        def show
          report_date = parse_date_param(params[:date] || params[:report_date])
          payload = DailyReports::Publishing.staff_workspace(
            access: current_access,
            student_id: params[:student_id],
            report_date: report_date
          )
          render json: payload, status: :ok
        end

        # PATCH /api/v1/staff/students/:student_id/daily_report
        def update
          report_date = parse_date_param(params[:report_date] || params[:date])
          payload = DailyReports::Publishing.update_draft!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_date: report_date,
            tutor_notes: params.key?(:tutor_notes) ? params[:tutor_notes] : nil,
            ai_highlight: params.key?(:ai_highlight) ? params[:ai_highlight] : nil,
            ai_detail: params.key?(:ai_detail) ? params[:ai_detail] : nil,
            ai_advice: params.key?(:ai_advice) ? params[:ai_advice] : nil,
            habit_rule_ids: params.key?(:habit_rule_ids) ? params[:habit_rule_ids] : nil
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/daily_report/photos
        def add_photo
          report_date = parse_date_param(params[:report_date] || params[:date])
          payload = DailyReports::Publishing.add_photo!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_date: report_date,
            uploaded_file: params[:file],
            is_handwriting_sample: params[:is_handwriting_sample],
            contains_mistake: params[:contains_mistake]
          )
          render json: payload, status: :created
        end

        # PATCH /api/v1/staff/students/:student_id/daily_report/photos/:photo_id
        def update_photo
          payload = DailyReports::Publishing.update_photo!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            photo_id: params[:photo_id],
            is_handwriting_sample: params.key?(:is_handwriting_sample) ? params[:is_handwriting_sample] : nil,
            contains_mistake: params.key?(:contains_mistake) ? params[:contains_mistake] : nil
          )
          render json: payload, status: :ok
        end

        # DELETE /api/v1/staff/students/:student_id/daily_report/photos/:photo_id
        def remove_photo
          payload = DailyReports::Publishing.remove_photo!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            photo_id: params[:photo_id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/daily_report/voice
        def attach_voice
          report_date = parse_date_param(params[:report_date] || params[:date])
          payload = DailyReports::Publishing.attach_voice!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_date: report_date,
            uploaded_file: params[:file]
          )
          render json: payload, status: :created
        end

        # POST /api/v1/staff/students/:student_id/daily_report/generate
        def generate
          report_date = parse_date_param(params[:report_date] || params[:date])
          payload = DailyReports::Publishing.enqueue_generate!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_date: report_date,
            tutor_notes: params.key?(:tutor_notes) ? params[:tutor_notes] : nil
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/daily_report/apply_template
        def apply_template
          report_date = parse_date_param(params[:report_date] || params[:date])
          payload = DailyReports::Publishing.apply_standard_template!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_date: report_date
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/daily_report/confirm_send
        def confirm_send
          report_date = parse_date_param(params[:report_date] || params[:date])
          payload = DailyReports::Publishing.confirm_send!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_date: report_date,
            ai_highlight: params.key?(:ai_highlight) ? params[:ai_highlight] : nil,
            ai_detail: params.key?(:ai_detail) ? params[:ai_detail] : nil,
            ai_advice: params.key?(:ai_advice) ? params[:ai_advice] : nil,
            habit_rule_ids: params.key?(:habit_rule_ids) ? params[:habit_rule_ids] : nil,
            guide_card_mistake_ids: params.key?(:guide_card_mistake_ids) ? params[:guide_card_mistake_ids] : nil,
            guide_card_edits: params.key?(:guide_card_edits) ? params[:guide_card_edits] : nil
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/daily_reports/:id/acknowledge_next_day_note
        def acknowledge_next_day_note
          payload = DailyReports::ParentEngagement.acknowledge_next_day_note!(
            access: current_access,
            actor: current_user,
            report_id: params[:id]
          )
          render json: payload, status: :ok
        end

        private

        def require_staff_role!
          require_active_role!(User::MANAGER, User::TUTOR)
        end

        def parse_date_param(raw)
          Input::IsoDate.parse!(
            raw,
            default: Date.current,
            message: "日报日期格式无效，请使用 YYYY-MM-DD 格式"
          )
        end
      end
    end
  end
end
