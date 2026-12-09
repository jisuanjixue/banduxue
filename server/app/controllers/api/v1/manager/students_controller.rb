module Api
  module V1
    module Manager
      class StudentsController < BaseController
        # GET /api/v1/manager/students
        def index
          Student.refresh_expired_statuses!
          today = Date.current

          base_scope = Student.includes(:campus, :school_class, :care_group)
          base_scope = base_scope.where(campus_id: params[:campus_id]) if params[:campus_id].present?
          base_scope = base_scope.where(care_group_id: params[:care_group_id]) if params[:care_group_id].present?
          base_scope = base_scope.where(school_class_id: params[:school_class_id]) if params[:school_class_id].present?

          filtered = base_scope
          if params[:lifecycle_status].present?
            filtered = filtered.where(lifecycle_status: params[:lifecycle_status])
          end
          if ActiveModel::Type::Boolean.new.cast(params[:expiring_soon])
            filtered = filtered.expiring_soon(today: today)
          end

          expiring_list = base_scope.expiring_soon(today: today).ordered

          render json: {
            students: filtered.ordered.map { |s| Students::Serializer.call(s, today: today) },
            expiring_soon_students: expiring_list.map { |s| Students::Serializer.call(s, today: today) },
            summary: {
              total_count: base_scope.count,
              in_care_count: base_scope.where(lifecycle_status: Student::IN_CARE).count,
              expired_count: base_scope.where(lifecycle_status: Student::EXPIRED).count,
              archived_count: base_scope.where(lifecycle_status: Student::ARCHIVED).count,
              expiring_soon_count: expiring_list.size
            }
          }, status: :ok
        end

        # POST /api/v1/manager/students
        def create
          attrs = student_params
          moderate_texts!(attrs[:full_name], attrs[:nickname])
          student = Student.create!(attrs)

          render json: { student: Students::Serializer.call(student) }, status: :created
        end

        # PATCH /api/v1/manager/students/:id
        def update
          student = Student.find(params[:id])
          attrs = student_params
          moderate_texts!(attrs[:full_name], attrs[:nickname])
          student.update!(attrs)

          render json: { student: Students::Serializer.call(student) }, status: :ok
        end

        # POST /api/v1/manager/students/:id/renew
        def renew
          student = Student.find(params[:id])
          target_date = parse_date_param(params[:care_expires_on])
          extend_days = params[:extend_days].presence || 30

          student.renew!(extend_days: extend_days, target_date: target_date)

          render json: { student: Students::Serializer.call(student) }, status: :ok
        rescue ArgumentError, Date::Error
          render_error(code: "validation_failed", message: "请提供有效的续期天数或托管到期日期", status: :unprocessable_entity)
        end

        # POST /api/v1/manager/students/:id/archive
        def archive
          student = Student.find(params[:id])
          student.archive!

          render json: { student: Students::Serializer.call(student) }, status: :ok
        end

        private

        def student_params
          params.permit(
            :campus_id,
            :school_class_id,
            :care_group_id,
            :full_name,
            :nickname,
            :grade,
            :care_expires_on,
            :lifecycle_status
          )
        end

        def parse_date_param(raw)
          return nil if raw.blank?

          Date.iso8601(raw.to_s)
        end
      end
    end
  end
end
