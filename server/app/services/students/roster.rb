module Students
  # Deep domain module owning Student (学员) roster queries and lifecycle writes
  # across Manager and Tutor perspectives.
  #
  # Consolidates what was previously split across Manager::StudentsController,
  # Tutor::StudentsController, and Students::ManagerIndexQuery:
  # - Real-time effective lifecycle queries without DB UPDATEs on GET
  # - Role-scoped expiring-soon alerts (Manager campus-wide vs Tutor responsible groups)
  # - Campus/student-scoped WeChat text moderation before persistence
  # - Automatic cross-campus update routing through `Students::TransferService`
  # - Renewal date parsing, archival, and explicit campus transfer delegation
  class Roster
    STUDENT_ATTR_KEYS = %i[
      campus_id
      school_class_id
      care_group_id
      full_name
      nickname
      grade
      care_expires_on
    ].freeze

    DEFAULT_RENEW_EXTEND_DAYS = 30
    RENEW_DATE_ERROR_MESSAGE = "请提供有效的续期天数或托管到期日期"
    TUTOR_CAMPUS_DENIED_MESSAGE = "当前辅导老师无权查看该校区的学员档案"

    class << self
      # Manager GET /api/v1/manager/students
      # Computes 5-metric lifecycle summary and expiring-soon list over the structurally
      # filtered scope before applying lifecycle_status / expiring_soon narrowing.
      def manager_index(
        access:,
        campus_id: nil,
        care_group_id: nil,
        school_class_id: nil,
        lifecycle_status: nil,
        expiring_soon: false,
        today: Date.current
      )
        base_scope = student_base_scope(access: access)

        if campus_id.present?
          access.authorize_campus!(campus_id.to_i)
          base_scope = base_scope.where(campus_id: campus_id)
        end
        if care_group_id.present?
          access.authorize_care_group!(care_group_id.to_i)
          base_scope = base_scope.where(care_group_id: care_group_id)
        end
        if school_class_id.present?
          access.authorize_school_class!(school_class_id.to_i)
          base_scope = base_scope.where(school_class_id: school_class_id)
        end

        all_students = base_scope.ordered(today: today).to_a

        filtered = all_students
        if lifecycle_status.present?
          status_str = lifecycle_status.to_s
          filtered = filtered.select { |student| student.effective_lifecycle_status(today: today) == status_str }
        end
        if ActiveModel::Type::Boolean.new.cast(expiring_soon)
          filtered = filtered.select { |student| student.expiring_soon?(today: today) }
        end

        expiring_list = all_students.select { |student| student.expiring_soon?(today: today) }

        {
          students: filtered.map { |student| Students::Serializer.call(student, today: today) },
          expiring_soon_students: expiring_list.map { |student| Students::Serializer.call(student, today: today) },
          summary: {
            total_count: all_students.size,
            in_care_count: all_students.count { |student| student.effective_lifecycle_status(today: today) == Student::IN_CARE },
            expired_count: all_students.count { |student| student.effective_lifecycle_status(today: today) == Student::EXPIRED },
            archived_count: all_students.count { |student| student.effective_lifecycle_status(today: today) == Student::ARCHIVED },
            expiring_soon_count: expiring_list.size
          }
        }
      end

      # Tutor GET /api/v1/tutor/students
      # Keeps Tutor expiring-soon alerts scoped to either the explicitly filtered CareGroup
      # or the Tutor's responsible CareGroups (`responsible_care_group_ids`).
      def tutor_index(
        access:,
        campus_id: nil,
        care_group_id: nil,
        lifecycle_status: nil,
        today: Date.current
      )
        if campus_id.present?
          access.authorize_campus!(campus_id, message: TUTOR_CAMPUS_DENIED_MESSAGE)
        end

        campus_students = student_base_scope(access: access)
        campus_students = campus_students.where(campus_id: campus_id) if campus_id.present?

        roster_scope = campus_students
        roster_scope = roster_scope.where(care_group_id: care_group_id) if care_group_id.present?
        if lifecycle_status.present?
          roster_scope = roster_scope.by_effective_lifecycle(lifecycle_status, today: today)
        end

        responsible_group_ids = access.responsible_care_group_ids(
          campus_ids: campus_id.presence
        )

        alert_scope = campus_students.expiring_soon(today: today)
        alert_scope =
          if care_group_id.present?
            alert_scope.where(care_group_id: care_group_id)
          else
            alert_scope.where(care_group_id: responsible_group_ids)
          end

        {
          students: roster_scope.ordered(today: today).map { |student| Students::Serializer.call(student, today: today) },
          expiring_soon_students: alert_scope.ordered(today: today).map { |student| Students::Serializer.call(student, today: today) }
        }
      end

      # Manager POST /api/v1/manager/students
      # Only authorizes present foreign keys so blank `campus_id` still surfaces as
      # ActiveRecord validation 422 while unauthorized present IDs fail fast with 403.
      def create!(access:, attributes:, actor: access.user)
        attrs = normalize_student_attributes(attributes)
        access.authorize_campus!(attrs[:campus_id]) if attrs[:campus_id].present?
        access.authorize_care_group!(attrs[:care_group_id]) if attrs[:care_group_id].present?
        access.authorize_school_class!(attrs[:school_class_id]) if attrs[:school_class_id].present?

        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:full_name], attrs[:nickname] ],
          user: actor,
          campus_id: attrs[:campus_id].presence
        )

        student = Student.create!(attrs)
        { student: Students::Serializer.call(student) }
      end

      # Manager PATCH /api/v1/manager/students/:id
      # Transparently routes campus changes through `Students::TransferService` so
      # L2/L3 memory ownership and audit logs stay atomic.
      def update!(
        access:,
        student_id:,
        attributes:,
        target_school_class_id: nil,
        target_care_group_id: nil,
        reason: nil,
        actor: access.user
      )
        student = access.load_staff_student!(student_id)
        attrs = normalize_student_attributes(attributes)

        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:full_name], attrs[:nickname] ],
          user: actor,
          student: student,
          campus_id: student.campus_id
        )

        target_campus_id = attrs[:campus_id].present? ? attrs[:campus_id].to_i : student.campus_id
        if target_campus_id != student.campus_id
          Students::TransferService.transfer!(
            access: access,
            actor: actor,
            student_id: student.id,
            target_campus_id: target_campus_id,
            target_school_class_id: attrs[:school_class_id] || target_school_class_id,
            target_care_group_id: attrs[:care_group_id] || target_care_group_id,
            reason: reason,
            extra_student_attrs: attrs.except(:campus_id, :school_class_id, :care_group_id)
          )
        else
          access.authorize_care_group!(attrs[:care_group_id]) if attrs[:care_group_id].present?
          access.authorize_school_class!(attrs[:school_class_id]) if attrs[:school_class_id].present?
          student.update!(attrs)
          { student: Students::Serializer.call(student) }
        end
      end

      # Manager POST /api/v1/manager/students/:id/renew
      def renew!(access:, student_id:, extend_days: nil, care_expires_on: nil, today: Date.current)
        student = access.load_staff_student!(student_id)
        target_date = Input::IsoDate.parse!(
          care_expires_on,
          code: "validation_failed",
          message: RENEW_DATE_ERROR_MESSAGE
        )
        resolved_extend_days = extend_days.presence || DEFAULT_RENEW_EXTEND_DAYS

        student.renew!(extend_days: resolved_extend_days, target_date: target_date, today: today)
        { student: Students::Serializer.call(student, today: today) }
      end

      # Manager POST /api/v1/manager/students/:id/archive
      def archive!(access:, student_id:)
        student = access.load_staff_student!(student_id)
        student.archive!
        { student: Students::Serializer.call(student) }
      end

      # Manager POST /api/v1/manager/students/:id/transfer
      def transfer!(
        access:,
        student_id:,
        target_campus_id:,
        target_school_class_id:,
        target_care_group_id:,
        reason: nil,
        actor: access.user
      )
        Students::TransferService.transfer!(
          access: access,
          actor: actor,
          student_id: student_id,
          target_campus_id: target_campus_id,
          target_school_class_id: target_school_class_id,
          target_care_group_id: target_care_group_id,
          reason: reason
        )
      end

      private

      def student_base_scope(access:)
        access.students.includes(:campus, :school_class, :care_group, :parent_student_bindings)
      end

      def normalize_student_attributes(raw)
        hash = raw.respond_to?(:to_h) ? raw.to_h : {}
        hash.symbolize_keys.slice(*STUDENT_ATTR_KEYS)
      end
    end
  end
end
