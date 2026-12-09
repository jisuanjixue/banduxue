module Api
  module V1
    module Parent
      # Bound-parent DailyReport viewing, read-receipt recording, quick reactions, and Next-Day Notes.
      # Strictly exposes ONLY `sent` reports (and enforces read-only access for expired/archived students).
      class DailyReportsController < Api::V1::Parent::BaseController
        # GET /api/v1/parent/students/:student_id/daily_reports
        def index
          payload = DailyReports::ParentEngagement.parent_index(
            access: current_access,
            student_id: params[:student_id],
            date: params[:date].presence
          )
          render json: payload, status: :ok
        end

        # GET /api/v1/parent/students/:student_id/daily_reports/:id
        def show
          payload = DailyReports::ParentEngagement.parent_show(
            access: current_access,
            student_id: params[:student_id],
            report_id: params[:id]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/parent/students/:student_id/daily_reports/:id/reaction
        def reaction
          payload = DailyReports::ParentEngagement.react_as_parent!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_id: params[:id],
            reaction: params[:reaction]
          )
          render json: payload, status: :ok
        end

        # PUT /api/v1/parent/students/:student_id/daily_reports/:id/next_day_note
        def next_day_note
          payload = DailyReports::ParentEngagement.save_next_day_note!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            report_id: params[:id],
            next_day_note: params[:next_day_note]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
