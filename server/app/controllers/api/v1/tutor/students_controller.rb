module Api
  module V1
    module Tutor
      # Read-only student roster & 0..5 day expiring-soon alerts scoped strictly
      # to campuses and care groups where the Tutor holds active assignments or lead duties.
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

          if params[:campus_id].present? && !allowed_campus_ids.include?(params[:campus_id].to_i)
            return render_error(
              code: "campus_access_denied",
              message: "当前辅导老师无权查看该校区的学员档案",
              status: :forbidden
            )
          end

          scoped_campus_ids = params[:campus_id].present? ? [ params[:campus_id].to_i ] : allowed_campus_ids
          campus_students = Student.includes(:campus, :school_class, :care_group, :parent_student_bindings)
            .where(campus_id: scoped_campus_ids)

          roster_scope = campus_students
          roster_scope = roster_scope.where(care_group_id: params[:care_group_id]) if params[:care_group_id].present?
          roster_scope = roster_scope.where(lifecycle_status: params[:lifecycle_status]) if params[:lifecycle_status].present?

          assigned_group_ids = assignments.where(campus_id: scoped_campus_ids).filter_map(&:care_group_id)
          lead_group_ids = CareGroup.where(campus_id: scoped_campus_ids, lead_tutor_user_id: current_user.id).pluck(:id)
          responsible_group_ids = (assigned_group_ids + lead_group_ids).uniq

          alert_scope = campus_students.expiring_soon(today: today)
          alert_scope =
            if params[:care_group_id].present?
              alert_scope.where(care_group_id: params[:care_group_id])
            else
              alert_scope.where(care_group_id: responsible_group_ids)
            end

          render json: {
            students: roster_scope.ordered.map { |s| Students::Serializer.call(s, today: today) },
            expiring_soon_students: alert_scope.ordered.map { |s| Students::Serializer.call(s, today: today) }
          }, status: :ok
        end
      end
    end
  end
end
