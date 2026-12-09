module Api
  module V1
    module Tutor
      # Allows an active Tutor to read their assigned campus(es), care groups, and school classes.
      class OrganizationsController < Api::V1::BaseController
        before_action :authenticate_user!

        # GET /api/v1/tutor/organization
        def show
          require_active_role!(User::TUTOR)
          return if performed?

          assignments = current_user.tutor_assignments
            .active
            .includes(campus: [ :school_classes, { care_groups: :lead_tutor_user } ], care_group: [])
            .ordered

          campuses = assignments.map(&:campus).uniq
          assigned_group_ids = assignments.filter_map(&:care_group_id)

          render json: {
            primary_care_group_id: assigned_group_ids.first,
            assigned_care_group_ids: assigned_group_ids,
            campuses: campuses.map { |campus| serialize_campus(campus, assigned_group_ids) }
          }, status: :ok
        end

        private

        def serialize_campus(campus, assigned_group_ids)
          {
            id: campus.id,
            name: campus.name,
            address: campus.address,
            contact_phone: campus.contact_phone,
            status: campus.status,
            care_groups: campus.care_groups.ordered.map do |group|
              {
                id: group.id,
                name: group.name,
                grade_band_description: group.grade_band_description,
                lead_tutor_user_id: group.lead_tutor_user_id,
                lead_tutor_name: group.lead_tutor_user&.display_label,
                is_primary: assigned_group_ids.include?(group.id)
              }
            end,
            school_classes: campus.school_classes.ordered.map do |sc|
              {
                id: sc.id,
                school_name: sc.school_name,
                grade: sc.grade,
                class_number: sc.class_number,
                full_name: sc.full_name
              }
            end
          }
        end
      end
    end
  end
end
