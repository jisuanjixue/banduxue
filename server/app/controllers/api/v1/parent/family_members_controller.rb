module Api
  module V1
    module Parent
      class FamilyMembersController < BaseController
        # GET /api/v1/parent/students/:student_id/family_members
        def index
          student, binding_record = find_bound_student_and_binding!(params[:student_id])
          return if performed?

          members = student.parent_student_bindings.includes(:user).ordered
          render json: {
            student_id: student.id,
            student_nickname: student.nickname,
            bound_count: members.size,
            max_parents: ParentStudentBinding::MAX_PARENTS_PER_STUDENT,
            is_primary_parent: binding_record.is_primary,
            members: members.map { |m| Family::Serializers.family_member(m, current_user_id: current_user.id) }
          }, status: :ok
        end

        # POST /api/v1/parent/students/:student_id/family_invitations
        def create_invitation
          student, _binding = find_bound_student_and_binding!(params[:student_id])
          return if performed?

          invitation = Family::BindingManager.issue_family_invitation!(
            student: student,
            primary_parent_user: current_user
          )

          render json: { invitation: Family::Serializers.invitation_issued(invitation) }, status: :created
        end

        # DELETE /api/v1/parent/students/:student_id/family_members/:id
        def destroy
          student, _binding = find_bound_student_and_binding!(params[:student_id])
          return if performed?

          remaining_count = Family::BindingManager.remove_family_member!(
            student: student,
            primary_parent_user: current_user,
            binding_id: params[:id]
          )

          render json: {
            removed: true,
            bound_count: remaining_count,
            max_parents: ParentStudentBinding::MAX_PARENTS_PER_STUDENT
          }, status: :ok
        end
      end
    end
  end
end
