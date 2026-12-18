module Students
  # Deep domain module owning same-brand cross-campus student transfers (学员同品牌跨校区转校).
  # Atomically migrates Student placement, active spaced-review queue MistakeRecords, L2
  # StudentKnowledgeSnapshots, L3 dual-zone StudentTutoringProfile (preserving Tutor Manual Notes
  # & revision logs via the `:system` write channel), and unpublished MistakeGuideCards while
  # preserving historical L1 billing/attendance/DailyReport stats on the originating campus.
  class TransferService
    class << self
      def transfer!(
        access:,
        actor:,
        student_id:,
        target_campus_id:,
        target_school_class_id:,
        target_care_group_id:,
        reason: nil,
        extra_student_attrs: {}
      )
        unless access&.manager?
          raise Access::DeniedError.new(
            code: "forbidden_role",
            message: "仅具备跨校区授权的管理员或品牌负责人可执行学员转校操作"
          )
        end

        student = Student.includes(:campus, :school_class, :care_group).find(student_id)
        access.authorize_campus!(
          student.campus_id,
          message: "当前账号无权操作原校区学员转出"
        )
        access.authorize_campus!(
          target_campus_id,
          message: "当前账号无权将学员转入未授权的目标校区"
        )

        target_campus = Campus.find(target_campus_id)
        if target_campus.id == student.campus_id
          raise DomainError.new(
            code: "same_campus_transfer",
            message: "目标校区与学员当前所属校区相同，无需执行跨校区转校"
          )
        end

        if student.lifecycle_status == Student::ARCHIVED
          raise DomainError.new(
            code: "archived_student_transfer_denied",
            message: "已归档学员暂不可直接跨校区转校，请先恢复或新建在托档案"
          )
        end

        target_school_class = SchoolClass.find_by(id: target_school_class_id, campus_id: target_campus.id)
        if target_school_class.nil?
          raise DomainError.new(
            code: "invalid_transfer_target",
            message: "目标日校班级不存在或不属于所选目标校区"
          )
        end

        target_care_group = CareGroup.find_by(id: target_care_group_id, campus_id: target_campus.id)
        if target_care_group.nil?
          raise DomainError.new(
            code: "invalid_transfer_target",
            message: "目标晚托组不存在或不属于所选目标校区"
          )
        end

        clean_reason = reason.to_s.strip.slice(0, StudentCampusTransfer::MAX_REASON_LENGTH)
        if clean_reason.present?
          Security::ContentModerationGuard.verify_text!(
            content: clean_reason,
            user: actor,
            student: student,
            campus_id: target_campus.id
          )
        end

        now = Time.current
        transfer_record = nil

        ActiveRecord::Base.transaction do
          student.lock!
          access.authorize_campus!(
            student.campus_id,
            message: "当前账号无权操作原校区学员转出"
          )

          from_campus_id = student.campus_id
          from_school_class_id = student.school_class_id
          from_care_group_id = student.care_group_id

          if from_campus_id == target_campus.id
            raise DomainError.new(
              code: "same_campus_transfer",
              message: "目标校区与学员当前所属校区相同，无需执行跨校区转校"
            )
          end

          student.update!(
            extra_student_attrs.merge(
              campus_id: target_campus.id,
              school_class_id: target_school_class.id,
              care_group_id: target_care_group.id
            )
          )

          migrated_counts = Students::CampusOwnershipManifest.migrate_for_transfer!(
            student: student,
            to_campus_id: target_campus.id,
            now: now
          )

          transfer_record = StudentCampusTransfer.create!(
            student_id: student.id,
            from_campus_id: from_campus_id,
            to_campus_id: target_campus.id,
            from_school_class_id: from_school_class_id,
            to_school_class_id: target_school_class.id,
            from_care_group_id: from_care_group_id,
            to_care_group_id: target_care_group.id,
            transferred_by_user: actor,
            reason: clean_reason,
            migrated_counts: migrated_counts,
            transferred_at: now
          )
        end

        reloaded_student = Student.includes(:campus, :school_class, :care_group, :parent_student_bindings).find(student.id)
        reloaded_transfer = StudentCampusTransfer.includes(:from_campus, :to_campus, :transferred_by_user).find(transfer_record.id)

        {
          student: Students::Serializer.call(reloaded_student),
          transfer: {
            id: reloaded_transfer.id,
            student_id: reloaded_transfer.student_id,
            from_campus_id: reloaded_transfer.from_campus_id,
            from_campus_name: reloaded_transfer.from_campus.name,
            to_campus_id: reloaded_transfer.to_campus_id,
            to_campus_name: reloaded_transfer.to_campus.name,
            from_school_class_id: reloaded_transfer.from_school_class_id,
            to_school_class_id: reloaded_transfer.to_school_class_id,
            from_care_group_id: reloaded_transfer.from_care_group_id,
            to_care_group_id: reloaded_transfer.to_care_group_id,
            reason: reloaded_transfer.reason,
            migrated_counts: reloaded_transfer.migrated_counts,
            transferred_by_name: Display::Formatting.user_name(reloaded_transfer.transferred_by_user, fallback: "管理员"),
            transferred_at: reloaded_transfer.transferred_at.iso8601
          }
        }
      end
    end
  end
end
