module Family
  # Deep domain module owning primary-parent invitations, family-sharing invitations,
  # the hard 6-parent-per-student quota invariant, idempotent acceptance, and co-parent removal.
  class BindingManager
    MAX_PARENTS_PER_STUDENT = ParentStudentBinding::MAX_PARENTS_PER_STUDENT
    INVITATION_TTL = 72.hours

    class Error < StandardError
      attr_reader :code

      def initialize(message, code: "family_binding_error")
        @code = code
        super(message)
      end
    end

    class ForbiddenError < Error; end
    class QuotaExceededError < Error; end
    class InvitationUnavailableError < Error; end

    def self.issue_primary_invitation!(student:, issuer:, issuer_role:)
      if issuer_role.to_s == User::TUTOR
        allowed = issuer.tutor_assignments.active.where(campus_id: student.campus_id).exists?
        unless allowed
          raise ForbiddenError.new("辅导老师仅可为所属校区学员签发家长绑定邀请", code: "campus_access_denied")
        end
      elsif issuer_role.to_s != User::MANAGER
        raise ForbiddenError.new("仅店长或所属校区辅导老师可签发首位家长绑定邀请", code: "forbidden_role")
      end

      if student.lifecycle_status == Student::ARCHIVED
        raise InvitationUnavailableError.new("已归档学员暂不支持签发绑定邀请", code: "student_archived")
      end

      if student.parent_student_bindings.where(is_primary: true).exists?
        raise InvitationUnavailableError.new("该学员已绑定首位主家长，请由主家长在“家人与邀请”中转发家庭共享卡片", code: "primary_parent_already_bound")
      end

      ParentBindingInvitation.create!(
        student: student,
        issued_by_user: issuer,
        invitation_type: ParentBindingInvitation::PRIMARY_PARENT,
        expires_at: INVITATION_TTL.from_now,
        max_uses: 1
      )
    end

    def self.issue_family_invitation!(student:, primary_parent_user:)
      ensure_primary_parent!(student: student, user: primary_parent_user)

      if student.lifecycle_status == Student::ARCHIVED
        raise InvitationUnavailableError.new("已归档学员暂不支持新增绑定家人", code: "student_archived")
      end

      bound_count = student.parent_student_bindings.count
      remaining = MAX_PARENTS_PER_STUDENT - bound_count
      if remaining <= 0
        raise QuotaExceededError.new("每位学员最多绑定 #{MAX_PARENTS_PER_STUDENT} 位家长，当前已达人数上限", code: "family_quota_reached")
      end

      ParentBindingInvitation.create!(
        student: student,
        issued_by_user: primary_parent_user,
        invitation_type: ParentBindingInvitation::FAMILY_MEMBER,
        expires_at: INVITATION_TTL.from_now,
        max_uses: remaining
      )
    end

    # Privacy-safe preview shown before phone authorization: reveals nickname, grade, and campus only.
    def self.preview_invitation(token:)
      invitation = ParentBindingInvitation.includes(student: [ :campus, :parent_student_bindings ]).find_by(token: token.to_s)
      return { valid: false, reason: "邀请链接无效或不存在" } if invitation.nil?

      student = invitation.student
      bound_count = student.parent_student_bindings.size
      remaining_quota = [ MAX_PARENTS_PER_STUDENT - bound_count, 0 ].max

      valid = true
      reason = nil
      if student.lifecycle_status == Student::ARCHIVED
        valid = false
        reason = "该学员档案已归档，无法继续绑定"
      elsif invitation.expired?
        valid = false
        reason = "该绑定邀请已过期，请联系重新转发"
      elsif invitation.revoked? || invitation.exhausted?
        valid = false
        reason = "该绑定邀请已使用完毕"
      elsif invitation.invitation_type == ParentBindingInvitation::PRIMARY_PARENT &&
          student.parent_student_bindings.any?(&:is_primary)
        valid = false
        reason = "该学员已完成首位主家长绑定"
      elsif remaining_quota <= 0
        valid = false
        reason = "该学员已绑定满 #{MAX_PARENTS_PER_STUDENT} 位家长"
      end

      {
        valid: valid,
        reason: reason,
        token: invitation.token,
        invitation_type: invitation.invitation_type,
        invitation_type_label: invitation.invitation_type == ParentBindingInvitation::PRIMARY_PARENT ? "首位主家长绑定邀请" : "邀请家人共同关注",
        student_nickname: student.nickname,
        student_grade: student.grade,
        campus_name: student.campus.name,
        bound_count: bound_count,
        max_parents: MAX_PARENTS_PER_STUDENT,
        remaining_quota: remaining_quota,
        expires_at: invitation.expires_at.iso8601
      }
    end

    def self.accept_invitation!(token:, user:, relation_label:, session: nil)
      cleaned_relation = relation_label.to_s.strip
      if cleaned_relation.empty?
        raise Error.new("请选择或填写您与学员的亲属称谓（如妈妈、爸爸）", code: "validation_failed")
      end

      Security::ContentModerationGuard.verify_text!(
        content: cleaned_relation,
        user: user,
        scene: Security::ContentModerationGuard::SCENE_PROFILE
      )

      invitation = ParentBindingInvitation.find_by(token: token.to_s)
      raise InvitationUnavailableError.new("邀请链接无效或不存在", code: "invitation_invalid") if invitation.nil?

      student = invitation.student

      result = nil
      student.with_lock do
        invitation.reload

        if student.lifecycle_status == Student::ARCHIVED
          raise InvitationUnavailableError.new("该学员档案已归档，无法绑定", code: "student_archived")
        end

        existing_binding = student.parent_student_bindings.find_by(user_id: user.id)
        if existing_binding.present?
          sync_parent_role_for!(user, promote_session: session)
          result = { binding: existing_binding, already_bound: true, student: student }
          next
        end

        unless invitation.usable?
          raise InvitationUnavailableError.new("该绑定邀请已过期或已使用完毕", code: "invitation_unavailable")
        end

        if student.parent_student_bindings.count >= MAX_PARENTS_PER_STUDENT
          raise QuotaExceededError.new("每位学员最多绑定 #{MAX_PARENTS_PER_STUDENT} 位家长，当前已达人数上限", code: "family_quota_reached")
        end

        is_primary = invitation.invitation_type == ParentBindingInvitation::PRIMARY_PARENT
        if is_primary && student.parent_student_bindings.where(is_primary: true).exists?
          raise InvitationUnavailableError.new("该学员已完成首位主家长绑定，请联系主家长邀请共享", code: "primary_parent_already_bound")
        end

        binding_record = student.parent_student_bindings.create!(
          user: user,
          relation_label: cleaned_relation,
          is_primary: is_primary,
          invited_by_user: invitation.issued_by_user
        )

        invitation.update!(
          used_count: invitation.used_count + 1,
          used_at: Time.current
        )

        sync_parent_role_for!(user, promote_session: session)
        result = { binding: binding_record, already_bound: false, student: student }
      end

      result
    end

    def self.remove_family_member!(student:, primary_parent_user:, binding_id:)
      ensure_primary_parent!(student: student, user: primary_parent_user)

      target = student.parent_student_bindings.find_by(id: binding_id)
      raise ActiveRecord::RecordNotFound, "未找到对应的家庭成员记录" if target.nil?

      if target.is_primary?
        raise Error.new("不能移除首位主家长", code: "cannot_remove_primary_parent")
      end

      removed_user = target.user
      ActiveRecord::Base.transaction do
        target.destroy!
        sync_parent_role_for!(removed_user)
      end

      student.parent_student_bindings.count
    end

    def self.sync_parent_role_for!(user, promote_session: nil)
      has_bindings = ParentStudentBinding.where(user_id: user.id).exists?
      role_record = user.user_roles.find_or_initialize_by(role: User::PARENT)

      if has_bindings
        role_record.active = true
        role_record.save!

        if user.active_role == User::GUEST
          user.update!(active_role: User::PARENT)
        end
        if promote_session.present? && promote_session.active_role == User::GUEST
          promote_session.update!(active_role: User::PARENT)
        end
      elsif role_record.persisted?
        role_record.update!(active: false)
        resolved = user.resolved_active_role
        user.update!(active_role: resolved) if user.active_role != resolved
      end
    end

    def self.ensure_primary_parent!(student:, user:)
      is_primary = student.parent_student_bindings.where(user_id: user.id, is_primary: true).exists?
      return if is_primary

      raise ForbiddenError.new("仅首位主家长可执行家庭成员邀请与移除操作", code: "primary_parent_required")
    end
    private_class_method :ensure_primary_parent!
  end
end
