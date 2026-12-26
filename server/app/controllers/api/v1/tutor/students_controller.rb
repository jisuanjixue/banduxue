module Api
  module V1
    module Tutor
      # Thin HTTP adapter delegating Tutor read-only student roster and expiring-soon alerts
      # to `Students::Roster`.
      class StudentsController < Api::V1::Tutor::BaseController
        # GET /api/v1/tutor/students
        def index
          render json: Students::Roster.tutor_index(
            access: current_access,
            campus_id: params[:campus_id],
            care_group_id: params[:care_group_id],
            lifecycle_status: params[:lifecycle_status]
          ), status: :ok
        end
      end
    end
  end
end
