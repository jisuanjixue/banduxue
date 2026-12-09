module Api
  module V1
    module Manager
      class TutorAssignmentsController < BaseController
        # GET /api/v1/manager/tutor_assignments
        def index
          scope = TutorAssignment.includes(:campus, :care_group, user: :user_roles).ordered
          scope = scope.where(campus_id: params[:campus_id]) if params[:campus_id].present?

          render json: {
            tutor_assignments: scope.map { |a| serialize_assignment(a) }
          }, status: :ok
        end

        # POST /api/v1/manager/tutor_assignments
        def create
          campus = Campus.find(params[:campus_id])
          care_group = params[:care_group_id].present? ? CareGroup.find(params[:care_group_id]) : nil
          moderate_texts!(params[:tutor_name])

          active = params.key?(:active) ? ActiveModel::Type::Boolean.new.cast(params[:active]) : true
          assignment = Organization::TutorWhitelistManager.create!(
            campus: campus,
            tutor_name: params[:tutor_name],
            phone_number: params[:phone_number],
            care_group: care_group,
            active: active
          )

          render json: { tutor_assignment: serialize_assignment(assignment) }, status: :created
        end

        # PATCH /api/v1/manager/tutor_assignments/:id
        def update
          assignment = TutorAssignment.find(params[:id])
          attrs = update_params
          moderate_texts!(attrs[:tutor_name])

          updated = Organization::TutorWhitelistManager.update!(
            assignment: assignment,
            attributes: attrs
          )

          render json: { tutor_assignment: serialize_assignment(updated) }, status: :ok
        end

        private

        def update_params
          permitted = params.permit(:tutor_name, :phone_number, :campus_id, :care_group_id, :active)
          if permitted.key?(:care_group_id) && permitted[:care_group_id].blank?
            permitted[:care_group_id] = nil
          end
          permitted
        end

        def serialize_assignment(assignment)
          {
            id: assignment.id,
            user_id: assignment.user_id,
            tutor_name: assignment.tutor_name,
            phone_number: assignment.phone_number,
            masked_phone: assignment.user.masked_phone,
            campus_id: assignment.campus_id,
            campus_name: assignment.campus.name,
            care_group_id: assignment.care_group_id,
            care_group_name: assignment.care_group&.name,
            active: assignment.active,
            status_label: assignment.active ? "已启用" : "已停用",
            user_roles: assignment.user.available_roles
          }
        end
      end
    end
  end
end
