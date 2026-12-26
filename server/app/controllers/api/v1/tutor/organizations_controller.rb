module Api
  module V1
    module Tutor
      # Thin HTTP adapter delegating Tutor campus/care-group/school-class overview
      # to `Organization::Directory`.
      class OrganizationsController < Api::V1::Tutor::BaseController
        # GET /api/v1/tutor/organization
        def show
          render json: Organization::Directory.tutor_overview(access: current_access), status: :ok
        end
      end
    end
  end
end
