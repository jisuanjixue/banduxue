module Api
  module V1
    module Manager
      class SchoolClassesController < BaseController
        # GET /api/v1/manager/campuses/:campus_id/school_classes
        def index
          campus = Campus.find(params[:campus_id])
          classes = campus.school_classes.ordered

          render json: {
            school_classes: classes.map { |sc| serialize_school_class(sc) }
          }, status: :ok
        end

        # POST /api/v1/manager/campuses/:campus_id/school_classes
        def create
          campus = Campus.find(params[:campus_id])
          attrs = school_class_params
          moderate_texts!(attrs[:school_name])
          school_class = campus.school_classes.create!(attrs)

          render json: { school_class: serialize_school_class(school_class) }, status: :created
        end

        # PATCH /api/v1/manager/school_classes/:id
        def update
          school_class = SchoolClass.find(params[:id])
          attrs = school_class_params
          moderate_texts!(attrs[:school_name])
          school_class.update!(attrs)

          render json: { school_class: serialize_school_class(school_class) }, status: :ok
        end

        private

        def school_class_params
          params.permit(:school_name, :grade, :class_number)
        end

        def serialize_school_class(school_class)
          {
            id: school_class.id,
            campus_id: school_class.campus_id,
            school_name: school_class.school_name,
            grade: school_class.grade,
            class_number: school_class.class_number,
            full_name: school_class.full_name
          }
        end
      end
    end
  end
end
