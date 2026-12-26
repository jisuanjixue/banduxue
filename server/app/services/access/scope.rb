module Access
  # Single deep authorization module for Manager, Tutor, Parent, and Guest perspectives.
  # Hides TutorAssignment, CareGroup#lead_tutor_user_id, ParentStudentBinding, and MediaAsset
  # privacy rules behind one small interface so every controller, domain module, and upload path
  # enforces identical Campus, CareGroup, Student, and Media invariants.
  class Scope
    attr_reader :user, :active_role

    # Authoritative Brand Owners (active Manager role with zero ManagerCampusAssignment rows).
    # Shared by WechatNotifier and ContentModerationGuard so all Manager lookups obey ADR-0008.
    def self.brand_owners
      active_managers
        .where.not(id: ManagerCampusAssignment.select(:user_id))
        .distinct
        .order(:id)
    end

    # Authoritative recipients for a Campus-scoped Manager event: Brand Owners plus
    # active Managers explicitly assigned to the target Campus (deduplicated).
    def self.managers_for_campus(campus_or_id)
      campus_id = campus_or_id.is_a?(Campus) ? campus_or_id.id : campus_or_id.to_i
      return User.none if campus_id <= 0

      assigned_user_ids = ManagerCampusAssignment.active.where(campus_id: campus_id).select(:user_id)
      unscoped = active_managers.where.not(id: ManagerCampusAssignment.select(:user_id))
      assigned = active_managers.where(id: assigned_user_ids)

      unscoped.or(assigned).distinct.order(:id)
    end

    def self.active_managers
      User.joins(:user_roles).where(user_roles: { role: User::MANAGER, active: true })
    end
    private_class_method :active_managers

    def initialize(user:, active_role:)
      @user = user
      @active_role = active_role.to_s
    end

    def manager?
      active_role == User::MANAGER
    end

    # When a Manager user has NO explicit ManagerCampusAssignment rows, they act as Brand Owner
    # across all campuses (preserving full backwards compatibility with V1 single-role fixtures).
    # Once >= 1 ManagerCampusAssignment row exists for the user, access is strictly limited to
    # their active assigned campuses.
    def brand_owner?
      return false unless manager? && user.present?

      !scoped_manager_assignments_configured?
    end

    def tutor?
      active_role == User::TUTOR
    end

    def parent?
      active_role == User::PARENT
    end

    def require_manager!(message: "仅管理员视角可执行该操作")
      return true if manager?

      raise Access::DeniedError.new(code: "forbidden_role", message: message)
    end

    # Authoritative Campus IDs accessible under the active role.
    def allowed_campus_ids
      return @allowed_campus_ids if defined?(@allowed_campus_ids)

      @allowed_campus_ids =
        if user.nil?
          []
        elsif manager?
          brand_owner? ? Campus.pluck(:id) : active_manager_campus_ids
        elsif tutor?
          active_tutor_assignments.map(&:campus_id).uniq
        elsif parent?
          Student.where(id: bound_student_ids).distinct.pluck(:campus_id)
        else
          []
        end
    end

    # Authoritative CareGroup IDs directly led or assigned to a Tutor (within active campuses).
    # Always computes the union of active TutorAssignment#care_group_id and CareGroup#lead_tutor_user_id.
    def responsible_care_group_ids(campus_ids: nil)
      return [] unless tutor? && user.present?

      target_campus_ids =
        if campus_ids.present?
          Array(campus_ids).map(&:to_i) & allowed_campus_ids
        else
          allowed_campus_ids
        end
      return [] if target_campus_ids.empty?

      assigned_ids = active_tutor_assignments
        .select { |assignment| target_campus_ids.include?(assignment.campus_id) }
        .filter_map(&:care_group_id)
      lead_ids = CareGroup
        .where(campus_id: target_campus_ids, lead_tutor_user_id: user.id)
        .pluck(:id)

      (assigned_ids + lead_ids).uniq
    end

    def bound_student_ids
      return @bound_student_ids if defined?(@bound_student_ids)

      @bound_student_ids =
        if parent? && user.present?
          user.parent_student_bindings.pluck(:student_id).uniq
        else
          []
        end
    end

    def campuses
      return Campus.ordered if brand_owner?
      return Campus.none if allowed_campus_ids.empty?

      Campus.where(id: allowed_campus_ids).ordered
    end

    def tutor_assignments
      return TutorAssignment.all if brand_owner?
      return TutorAssignment.where(campus_id: allowed_campus_ids) if manager? || tutor?

      TutorAssignment.none
    end

    def trial_passes
      return TrialPass.none unless manager?
      return TrialPass.all if brand_owner?
      return TrialPass.none if allowed_campus_ids.empty?

      TrialPass.where(campus_id: allowed_campus_ids)
    end

    def guest_leads
      return GuestLead.none unless manager?
      return GuestLead.all if brand_owner?
      return GuestLead.none if allowed_campus_ids.empty?

      # Scoped Managers only see leads referred from their campuses or carrying a TrialPass
      # for their campuses; unassigned organic leads stay Brand-Owner-only (ADR-0008).
      GuestLead.where(referrer_campus_id: allowed_campus_ids).or(
        GuestLead.where(id: TrialPass.where(campus_id: allowed_campus_ids).select(:guest_lead_id))
      )
    end

    def available_care_groups
      return CareGroup.includes(:campus).ordered if brand_owner?
      return CareGroup.none if allowed_campus_ids.empty?

      CareGroup.includes(:campus).where(campus_id: allowed_campus_ids).ordered
    end

    def available_school_classes
      return SchoolClass.includes(:campus).ordered if brand_owner?
      return SchoolClass.none if allowed_campus_ids.empty?

      SchoolClass.includes(:campus).where(campus_id: allowed_campus_ids).ordered
    end

    def students
      return Student.all if brand_owner?
      return Student.where(campus_id: allowed_campus_ids) if manager? || tutor?
      return Student.where(id: bound_student_ids) if parent?

      Student.none
    end

    def campus_allowed?(campus_id)
      return false if campus_id.blank?
      return true if brand_owner?

      allowed_campus_ids.include?(campus_id.to_i)
    end

    def own_care_group?(care_group_id)
      return false if care_group_id.blank?

      responsible_care_group_ids.include?(care_group_id.to_i)
    end

    def student_accessible?(student)
      return false if student.nil? || user.nil?

      if brand_owner?
        true
      elsif manager? || tutor?
        campus_allowed?(student.campus_id)
      elsif parent?
        bound_student_ids.include?(student.id)
      else
        false
      end
    end

    def media_accessible?(media_asset)
      return false if media_asset.nil? || user.nil? || active_role.blank?

      if brand_owner?
        true
      elsif manager? || tutor?
        scoped_campus_id = media_asset.campus_id || media_asset.student&.campus_id
        if scoped_campus_id.present?
          campus_allowed?(scoped_campus_id)
        else
          # Fail-closed for unscoped legacy media: only uploader/owner may read.
          media_asset.uploaded_by_id == user.id || media_asset.owner_user_id == user.id
        end
      elsif parent?
        return false if %w[voice_comment practice_sheet].include?(media_asset.category)
        if media_asset.category == "referral_qrcode"
          return media_asset.owner_user_id == user.id &&
            media_asset.student_id.present? &&
            bound_student_ids.include?(media_asset.student_id)
        end

        if media_asset.student_id.present?
          return false unless bound_student_ids.include?(media_asset.student_id)

          # Block bound parents from signing unsent DailyReport draft photos directly.
          attached_report_statuses = DailyReportPhoto.joins(:daily_report)
            .where(media_asset_id: media_asset.id)
            .pluck("daily_reports.status")
          if attached_report_statuses.any? && attached_report_statuses.none? { |st| st == DailyReport::STATUS_SENT }
            return false
          end

          true
        else
          media_asset.owner_user_id == user.id || media_asset.uploaded_by_id == user.id
        end
      elsif active_role == User::GUEST
        media_asset.category == "guest_diagnosis" &&
          media_asset.student_id.nil? &&
          (media_asset.owner_user_id == user.id || media_asset.uploaded_by_id == user.id)
      else
        false
      end
    end

    def authorize_campus!(campus_id, message: "当前账号无权查看或操作该校区的数据")
      return true if campus_allowed?(campus_id)

      raise Access::DeniedError.new(code: "campus_access_denied", message: message)
    end

    def load_campus!(campus_id, message: "当前账号无权查看或操作该校区的数据")
      authorize_campus!(campus_id, message: message)
      Campus.find(campus_id)
    end

    def load_tutor_assignment!(assignment_id, message: "当前管理员无权修改其他校区的辅导老师白名单")
      assignment = TutorAssignment.find(assignment_id)
      authorize_campus!(assignment.campus_id, message: message)
      assignment
    end

    def load_trial_pass!(trial_pass_id: nil, code: nil, message: "当前管理员仅可查看或操作获授权校区的《试托体验卡》")
      require_manager!(message: "仅管理员视角可操作《试托体验卡》")

      pass =
        if trial_pass_id.present?
          found = TrialPass.find_by(id: trial_pass_id)
          if found.nil?
            raise DomainError.new(code: "trial_pass_not_found", message: "未找到对应的《试托体验卡》记录", status: :not_found)
          end
          found
        else
          cleaned_code = code.to_s.strip.upcase
          if cleaned_code.empty?
            raise DomainError.new(code: "missing_code", message: "请输入或扫描电子核销码")
          end

          found = TrialPass.find_by(code: cleaned_code)
          if found.nil?
            raise DomainError.new(
              code: "trial_pass_not_found",
              message: "未找到核销码「#{cleaned_code}」对应的《试托体验卡》，请核对后重试",
              status: :not_found
            )
          end
          found
        end

      authorize_campus!(pass.campus_id, message: message)
      pass
    end

    def authorize_care_group!(care_group_id)
      group = CareGroup.includes(:campus).find_by(id: care_group_id)
      if group.nil? || !campus_allowed?(group.campus_id)
        raise Access::DeniedError.new(
          code: "campus_access_denied",
          message: "当前账号无权查看或操作其他校区的晚托组"
        )
      end

      group
    end

    def authorize_school_class!(school_class_id)
      school_class = SchoolClass.includes(:campus).find_by(id: school_class_id)
      if school_class.nil? || !campus_allowed?(school_class.campus_id)
        raise Access::DeniedError.new(
          code: "campus_access_denied",
          message: "当前账号无权查看或操作其他校区的日校班级"
        )
      end

      school_class
    end

    def authorize_student!(student, message: nil)
      return true if student_accessible?(student)

      if manager?
        raise Access::DeniedError.new(
          code: "campus_access_denied",
          message: message || "当前管理员仅可查看或操作获授权校区的数据"
        )
      elsif tutor?
        raise Access::DeniedError.new(
          code: "campus_access_denied",
          message: message || "严禁跨校区操作其他校区学员的数据"
        )
      elsif parent?
        raise Access::DeniedError.new(
          code: "student_access_denied",
          message: message || "当前家长账号未绑定该学员，无权访问其档案"
        )
      elsif active_role == User::GUEST
        raise Access::DeniedError.new(
          code: "guest_access_denied",
          message: message || "当前为访客视角，暂无权访问校区内部学员数据"
        )
      else
        raise Access::DeniedError.new(
          code: "forbidden_role",
          message: message || "当前视角无权访问该学员档案"
        )
      end
    end

    def authorize_staff_student!(student, message: "仅可操作所属获授权校区学员的数据")
      if brand_owner?
        true
      elsif manager? || tutor?
        return true if campus_allowed?(student.campus_id)

        raise Access::DeniedError.new(code: "campus_access_denied", message: message)
      else
        raise Access::DeniedError.new(
          code: "forbidden_role",
          message: "仅管理员或所属校区辅导老师可执行该操作"
        )
      end
    end

    def load_staff_student!(
      student_id,
      message: "仅可操作所属获授权校区学员的数据",
      require_in_care: false,
      in_care_message: nil,
      today: Date.current
    )
      student = Student.includes(:campus, :school_class, :care_group).find(student_id)
      authorize_staff_student!(student, message: message)
      ensure_student_in_care!(student, today: today, message: in_care_message) if require_in_care
      student
    end

    def ensure_student_in_care!(student, today: Date.current, message: nil)
      return true if student.in_care_on?(today: today)

      raise DomainError.new(
        code: "student_not_in_care",
        message: message.presence || "该学员当前未处于在托状态，暂不可执行该操作"
      )
    end

    def authorize_parent_student_binding!(student_id)
      unless parent? && user.present?
        raise Access::DeniedError.new(
          code: "forbidden_role",
          message: "当前视角无权执行家长端操作"
        )
      end

      binding_record = user.parent_student_bindings
        .includes(student: [ :campus, :school_class, :care_group, :parent_student_bindings ])
        .find_by(student_id: student_id)

      if binding_record.nil?
        raise Access::DeniedError.new(
          code: "student_access_denied",
          message: "当前家长账号未绑定该学员，无权查看其档案"
        )
      end

      [ binding_record.student, binding_record ]
    end

    def authorize_media!(media_asset)
      return true if media_accessible?(media_asset)

      raise Access::DeniedError.new(
        code: "media_access_denied",
        message: "当前账号视角无权查看该隐私媒体文件"
      )
    end

    private

    def active_tutor_assignments
      return @active_tutor_assignments if defined?(@active_tutor_assignments)

      @active_tutor_assignments =
        if tutor? && user.present?
          user.tutor_assignments.active.ordered.to_a
        else
          []
        end
    end

    def scoped_manager_assignments_configured?
      return @scoped_manager_assignments_configured if defined?(@scoped_manager_assignments_configured)

      @scoped_manager_assignments_configured =
        manager? && user.present? && user.manager_campus_assignments.exists?
    end

    def active_manager_campus_ids
      return @active_manager_campus_ids if defined?(@active_manager_campus_ids)

      @active_manager_campus_ids =
        if manager? && user.present?
          user.manager_campus_assignments.active.distinct.pluck(:campus_id)
        else
          []
        end
    end
  end
end
