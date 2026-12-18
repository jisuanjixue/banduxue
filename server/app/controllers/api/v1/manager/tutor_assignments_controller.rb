module Api
  module V1
    module Manager
      class TutorAssignmentsController < BaseController
        # GET /api/v1/manager/tutor_assignments
        def index
          scope = current_access.tutor_assignments.includes(:campus, :care_group, user: :user_roles).ordered
          if params[:campus_id].present?
            campus = load_authorized_campus!
            scope = scope.where(campus_id: campus.id)
          end

          render json: {
            tutor_assignments: scope.map { |a| Organization::Serializers.tutor_assignment(a) }
          }, status: :ok
        end

        # POST /api/v1/manager/tutor_assignments
        def create
          campus = load_authorized_campus!(params[:campus_id], message: "当前管理员无权为未授权校区添加辅导老师白名单")
          care_group = params[:care_group_id].present? ? current_access.authorize_care_group!(params[:care_group_id]) : nil
          moderate_texts!(params[:tutor_name])

          active = params.key?(:active) ? ActiveModel::Type::Boolean.new.cast(params[:active]) : true
          assignment = Organization::TutorWhitelistManager.create!(
            campus: campus,
            tutor_name: params[:tutor_name],
            phone_number: params[:phone_number],
            care_group: care_group,
            active: active
          )

          render json: { tutor_assignment: Organization::Serializers.tutor_assignment(assignment) }, status: :created
        end

        # PATCH /api/v1/manager/tutor_assignments/:id
        def update
          assignment = current_access.load_tutor_assignment!(params[:id], message: "当前管理员无权修改其他校区的辅导老师白名单")
          attrs = update_params
          if attrs[:campus_id].present?
            current_access.authorize_campus!(attrs[:campus_id], message: "当前管理员无权将辅导老师调拨至未授权校区")
          end
          if attrs[:care_group_id].present?
            current_access.authorize_care_group!(attrs[:care_group_id])
          end
          moderate_texts!(attrs[:tutor_name])

          updated = Organization::TutorWhitelistManager.update!(
            assignment: assignment,
            attributes: attrs
          )

          render json: { tutor_assignment: Organization::Serializers.tutor_assignment(updated) }, status: :ok
        end

        private

        def update_params
          permitted = params.permit(:tutor_name, :phone_number, :campus_id, :care_group_id, :active)
          if permitted.key?(:care_group_id) && permitted[:care_group_id].blank?
            permitted[:care_group_id] = nil
          end
          permitted
        end
      end
    end
  end
end
