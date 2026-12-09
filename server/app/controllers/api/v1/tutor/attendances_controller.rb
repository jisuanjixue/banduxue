module Api
  module V1
    module Tutor
      # Daily attendance roster ("接校日报") and single/batch check-in & check-out
      # actions with same-campus cross-group collaborative coverage and audit trail.
      class AttendancesController < Api::V1::BaseController
        before_action :authenticate_user!
        before_action :require_tutor_role!

        rescue_from Attendance::DomainError do |error|
          render_error(code: error.code, message: error.message, status: error.http_status)
        end

        # GET /api/v1/tutor/attendances
        def index
          payload = Attendance::TutorRosterQuery.call(
            user: current_user,
            care_group_id: params[:care_group_id],
            date: params[:date]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/tutor/attendances/check_in
        def check_in
          ids, is_batch = extract_target_students
          result = Attendance::CheckInOutService.check_in!(
            user: current_user,
            student_ids: ids,
            batch: is_batch,
            attendance_date: params[:attendance_date]
          )
          render json: result, status: :ok
        end

        # POST /api/v1/tutor/attendances/check_out
        def check_out
          ids, is_batch = extract_target_students
          result = Attendance::CheckInOutService.check_out!(
            user: current_user,
            student_ids: ids,
            batch: is_batch,
            attendance_date: params[:attendance_date]
          )
          render json: result, status: :ok
        end

        private

        def require_tutor_role!
          require_active_role!(User::TUTOR)
        end

        def extract_target_students
          if params[:student_ids].is_a?(Array)
            [ params[:student_ids], true ]
          elsif params[:student_id].present?
            [ [ params[:student_id] ], false ]
          else
            [ [], false ]
          end
        end
      end
    end
  end
end
