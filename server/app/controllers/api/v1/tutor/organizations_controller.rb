module Api
  module V1
    module Tutor
      # Allows an active Tutor to read their authorized campus(es), care groups, and school classes.
      # Uses Access::Scope so lead-tutor care groups and assigned care groups stay consistent everywhere.
      class OrganizationsController < Api::V1::Tutor::BaseController
        # GET /api/v1/tutor/organization
        def show
          campuses = current_access.campuses
            .includes(:school_classes, care_groups: :lead_tutor_user)
            .to_a
          responsible_group_ids = current_access.responsible_care_group_ids

          render json: {
            primary_care_group_id: responsible_group_ids.first,
            assigned_care_group_ids: responsible_group_ids,
            campuses: campuses.map { |campus| serialize_campus(campus, responsible_group_ids) }
          }, status: :ok
        end

        private

        def serialize_campus(campus, responsible_group_ids)
          Organization::Serializers.campus(campus).merge(
            care_groups: campus.care_groups.ordered.map do |group|
              Organization::Serializers.care_group(group, assigned_group_ids: responsible_group_ids)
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
