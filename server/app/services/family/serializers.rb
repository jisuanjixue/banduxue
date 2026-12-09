module Family
  # Canonical JSON serializers for parent invitations, family members, and parent-scoped student views.
  module Serializers
    module_function

    def invitation_preview(invitation:, eligibility:)
      student = invitation.student
      bound_count = eligibility[:bound_count]
      remaining_quota = [ ParentStudentBinding::MAX_PARENTS_PER_STUDENT - bound_count, 0 ].max

      {
        valid: eligibility[:valid],
        code: eligibility[:code],
        reason: eligibility[:reason],
        token: invitation.token,
        invitation_type: invitation.invitation_type,
        invitation_type_label: invitation.invitation_type == ParentBindingInvitation::PRIMARY_PARENT ? "首位主家长绑定邀请" : "邀请家人共同关注",
        student_nickname: student.nickname,
        student_grade: student.grade,
        campus_name: student.campus.name,
        bound_count: bound_count,
        max_parents: ParentStudentBinding::MAX_PARENTS_PER_STUDENT,
        remaining_quota: remaining_quota,
        expires_at: invitation.expires_at.iso8601
      }
    end

    def invitation_issued(invitation)
      student = invitation.student
      bound_count = student.parent_student_bindings.count
      {
        id: invitation.id,
        token: invitation.token,
        invitation_type: invitation.invitation_type,
        student_id: student.id,
        student_nickname: student.nickname,
        student_grade: student.grade,
        campus_name: student.campus.name,
        expires_at: invitation.expires_at.iso8601,
        max_uses: invitation.max_uses,
        remaining_quota: [ ParentStudentBinding::MAX_PARENTS_PER_STUDENT - bound_count, 0 ].max,
        share_path: "/pages/invite-bind/index?token=#{invitation.token}",
        share_title: "邀请您绑定伴读学学员「#{student.nickname}」，同步查收托管动态与学情日报"
      }
    end

    def family_member(binding_record, current_user_id: nil)
      {
        id: binding_record.id,
        user_id: binding_record.user_id,
        relation_label: binding_record.relation_label,
        display_name: binding_record.user.display_label,
        masked_phone: binding_record.user.masked_phone,
        is_primary: binding_record.is_primary,
        is_self: current_user_id.present? && binding_record.user_id == current_user_id,
        bound_at: binding_record.created_at.iso8601
      }
    end

    def parent_student(student, binding_record, today: Date.current)
      Students::Serializer.call(student, today: today).merge(
        campus_contact_phone: student.campus.contact_phone,
        is_primary_parent: binding_record.is_primary,
        relation_label: binding_record.relation_label,
        max_parents: ParentStudentBinding::MAX_PARENTS_PER_STUDENT
      )
    end
  end
end
