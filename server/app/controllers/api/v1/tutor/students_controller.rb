module Api
  module V1
    module Tutor
      # Read-only student roster & 0..5 day expiring-soon alerts scoped strictly
      # through Access::Scope to campuses and care groups where the Tutor holds active duties.
      class StudentsController < Api::V1::Tutor::BaseController
        # GET /api/v1/tutor/students
        def index
          today = Date.current

          if params[:campus_id].present?
            current_access.authorize_campus!(
              params[:campus_id],
              message: "当前辅导老师无权查看该校区的学员档案"
            )
          end

          campus_students = current_access.students
            .includes(:campus, :school_class, :care_group, :parent_student_bindings)
          campus_students = campus_students.where(campus_id: params[:campus_id]) if params[:campus_id].present?

          roster_scope = campus_students
          roster_scope = roster_scope.where(care_group_id: params[:care_group_id]) if params[:care_group_id].present?
          if params[:lifecycle_status].present?
            roster_scope = roster_scope.by_effective_lifecycle(params[:lifecycle_status], today: today)
          end

          responsible_group_ids = current_access.responsible_care_group_ids(
            campus_ids: params[:campus_id].presence
          )

          alert_scope = campus_students.expiring_soon(today: today)
          alert_scope =
            if params[:care_group_id].present?
              alert_scope.where(care_group_id: params[:care_group_id])
            else
              alert_scope.where(care_group_id: responsible_group_ids)
            end

          render json: {
            students: roster_scope.ordered(today: today).map { |s| Students::Serializer.call(s, today: today) },
            expiring_soon_students: alert_scope.ordered(today: today).map { |s| Students::Serializer.call(s, today: today) }
          }, status: :ok
        end
      end
    end
  end
end
