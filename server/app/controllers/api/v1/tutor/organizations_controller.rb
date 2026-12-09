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
          Organization::Serializers.campus(campus).merge(
            care_groups: campus.care_groups.ordered.map do |group|
              Organization::Serializers.care_group(group, assigned_group_ids: assigned_group_ids)
            end,
            school_classes: campus.school_classes.ordered.map do |sc|
              Organization::Serializers.school_class(sc)
            end
          )
        end
      end
    end
  end
end
