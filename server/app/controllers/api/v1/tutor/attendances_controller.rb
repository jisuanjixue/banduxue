module Api
  module V1
    module Tutor
      # Daily attendance roster ("接校日报") and single/batch check-in & check-out
      # actions with same-campus cross-group collaborative coverage and audit trail.
      class AttendancesController < Api::V1::BaseController
        before_action :authenticate_user!

        # GET /api/v1/tutor/attendances
        def index
          require_active_role!(User::TUTOR)
          return if performed?

          payload = Attendance::TutorRosterQuery.call(
            user: current_user,
            care_group_id: params[:care_group_id],
            date: params[:date]
          )
          render json: payload, status: :ok
        rescue Attendance::LeaveManager::DomainError => e
          render_error(code: e.code, message: e.message, status: e.http_status)
        end

        # POST /api/v1/tutor/attendances/check_in
        def check_in
          require_active_role!(User::TUTOR)
          return if performed?

          ids, is_batch = extract_target_students
          result = Attendance::CheckInOutService.check_in!(
            user: current_user,
            student_ids: ids,
            batch: is_batch,
            attendance_date: params[:attendance_date]
          )
          render json: result, status: :ok
        rescue Attendance::LeaveManager::DomainError => e
          render_error(code: e.code, message: e.message, status: e.http_status)
        end

        # POST /api/v1/tutor/attendances/check_out
        def check_out
          require_active_role!(User::TUTOR)
          return if performed?

          ids, is_batch = extract_target_students
          result = Attendance::CheckInOutService.check_out!(
            user: current_user,
            student_ids: ids,
            batch: is_batch,
            attendance_date: params[:attendance_date]
          )
          render json: result, status: :ok
        rescue Attendance::LeaveManager::DomainError => e
          render_error(code: e.code, message: e.message, status: e.http_status)
        end

        private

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
