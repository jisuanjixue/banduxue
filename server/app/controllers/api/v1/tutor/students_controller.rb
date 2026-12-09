module Api
  module V1
    module Tutor
      # Read-only student roster & 0..5 day expiring-soon alerts scoped strictly
      # to campuses and care groups where the Tutor holds active assignments.
      class StudentsController < Api::V1::BaseController
        before_action :authenticate_user!

        # GET /api/v1/tutor/students
        def index
          require_active_role!(User::TUTOR)
          return if performed?

          Student.refresh_expired_statuses!
          today = Date.current

          assignments = current_user.tutor_assignments.active
          allowed_campus_ids = assignments.pluck(:campus_id).uniq
          assigned_group_ids = assignments.filter_map(&:care_group_id).uniq

          if params[:campus_id].present? && !allowed_campus_ids.include?(params[:campus_id].to_i)
            return render_error(
              code: "campus_access_denied",
              message: "当前辅导老师无权查看该校区的学员档案",
              status: :forbidden
            )
          end

          scope = Student.includes(:campus, :school_class, :care_group)
            .where(campus_id: allowed_campus_ids)
          scope = scope.where(campus_id: params[:campus_id]) if params[:campus_id].present?
          scope = scope.where(care_group_id: params[:care_group_id]) if params[:care_group_id].present?
          scope = scope.where(lifecycle_status: params[:lifecycle_status]) if params[:lifecycle_status].present?

          alert_scope = Student.includes(:campus, :school_class, :care_group)
            .where(campus_id: allowed_campus_ids)
            .expiring_soon(today: today)

          if params[:care_group_id].present?
            alert_scope = alert_scope.where(care_group_id: params[:care_group_id])
          elsif assigned_group_ids.any?
            alert_scope = alert_scope.where(care_group_id: assigned_group_ids)
          end

          render json: {
            students: scope.ordered.map { |s| Students::Serializer.call(s, today: today) },
            expiring_soon_students: alert_scope.ordered.map { |s| Students::Serializer.call(s, today: today) }
          }, status: :ok
        end
      end
    end
  end
end
