require "stringio"

module Media
  # Enforces Access::Scope authorization and WechatGateway image content moderation
  # BEFORE persisting the MediaAsset record or ActiveStorage::Blob into private object storage.
  class PrivateMediaUploader
    def self.call(user:, uploaded_file:, active_role: nil, access: nil, category: "general", owner_user: nil, student_id: nil, campus_id: nil)
      scope = access || Access::Scope.new(user: user, active_role: active_role || user.resolved_active_role)
      student, resolved_campus_id = resolve_and_authorize_target!(
        scope: scope,
        student_id: student_id,
        campus_id: campus_id
      )

      bytes = Security::ContentModerationGuard.verify_image!(
        uploaded_file: uploaded_file,
        user: user
      )

      ActiveRecord::Base.transaction do
        asset = MediaAsset.create!(
          uploaded_by: user,
          owner_user: owner_user || user,
          student: student,
          campus_id: resolved_campus_id,
          category: category.presence || "general",
          moderation_status: "approved"
        )
        asset.file.attach(
          io: StringIO.new(bytes),
          filename: uploaded_file.original_filename.presence || "media.png",
          content_type: uploaded_file.content_type.presence || "image/png"
        )
        asset
      end
    end

    def self.resolve_and_authorize_target!(scope:, student_id:, campus_id:)
      if student_id.present?
        student = Student.find(student_id)
        scope.authorize_student!(student)
        return [ student, student.campus_id ]
      end

      if campus_id.present?
        campus = Campus.find(campus_id)
        scope.authorize_campus!(campus.id, message: "当前账号无权向该校区上传媒体文件")
        return [ nil, campus.id ]
      end

      [ nil, nil ]
    end
    private_class_method :resolve_and_authorize_target!
  end
end
