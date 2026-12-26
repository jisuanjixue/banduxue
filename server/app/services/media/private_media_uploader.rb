require "stringio"

module Media
  # Enforces Access::Scope authorization and WechatGateway image content moderation
  # BEFORE persisting the MediaAsset record or ActiveStorage::Blob into private object storage.
  class PrivateMediaUploader
    MAX_AUDIO_BYTES = 10 * 1024 * 1024
    ALLOWED_AUDIO_TYPES = %w[
      audio/mpeg audio/mp3 audio/mp4 audio/m4a audio/x-m4a
      audio/wav audio/x-wav audio/aac audio/ogg audio/webm application/octet-stream
    ].freeze

    def self.call(user:, uploaded_file:, active_role: nil, access: nil, category: "general", owner_user: nil, student_id: nil, campus_id: nil)
      scope = access || Access::Scope.new(user: user, active_role: active_role || user.resolved_active_role)
      student, resolved_campus_id = resolve_and_authorize_target!(
        scope: scope,
        student_id: student_id,
        campus_id: campus_id
      )

      resolved_category = category.presence || "general"
      bytes =
        if resolved_category == "voice_comment"
          read_and_validate_audio!(uploaded_file)
        else
          # Forward student & campus context so live WeChat image moderation can fall back
          # to a real campus staff openid when needed.
          Security::ContentModerationGuard.verify_image!(
            uploaded_file: uploaded_file,
            user: user,
            student: student,
            campus_id: resolved_campus_id
          )
        end

      ActiveRecord::Base.transaction do
        asset = MediaAsset.create!(
          uploaded_by: user,
          owner_user: owner_user || user,
          student: student,
          campus_id: resolved_campus_id,
          category: resolved_category,
          moderation_status: "approved"
        )
        asset.file.attach(
          io: StringIO.new(bytes),
          filename: uploaded_file.original_filename.presence || default_filename_for(resolved_category),
          content_type: uploaded_file.content_type.presence || default_content_type_for(resolved_category)
        )
        asset
      end
    end

    # Stores server-generated private files (such as A4 PDF PracticeSheets) through the
    # same private-bucket invariant and transactional attachment path as user uploads.
    def self.store_generated!(owner_user:, student:, campus_id:, category:, bytes:, filename:, content_type:)
      raise "Storage must not be public" if ActiveStorage::Blob.service.public?
      raise ArgumentError, "generated private file bytes cannot be empty" if bytes.to_s.b.empty?

      ActiveRecord::Base.transaction do
        asset = MediaAsset.create!(
          uploaded_by: owner_user,
          owner_user: owner_user,
          student: student,
          campus_id: campus_id || student&.campus_id,
          category: category,
          moderation_status: "approved"
        )
        asset.file.attach(
          io: StringIO.new(bytes.to_s.b),
          filename: filename,
          content_type: content_type
        )
        asset
      end
    end

    def self.read_and_validate_audio!(uploaded_file)
      bytes = Security::ContentModerationGuard.read_uploaded_bytes(uploaded_file)

      if bytes.empty?
        raise DomainError.new(code: "empty_audio_file", message: "录制的语音文件为空，请重新按住录音")
      end

      if bytes.bytesize > MAX_AUDIO_BYTES
        raise DomainError.new(code: "audio_too_large", message: "单条语音文件不能超过 10MB")
      end

      ctype = uploaded_file.content_type.to_s.downcase
      if ctype.present? && !ALLOWED_AUDIO_TYPES.include?(ctype)
        raise DomainError.new(code: "invalid_audio_type", message: "仅支持 MP3/M4A/WAV/AAC 等标准语音格式")
      end

      bytes
    end
    private_class_method :read_and_validate_audio!

    def self.default_filename_for(category)
      category == "voice_comment" ? "voice_comment.mp3" : "media.png"
    end
    private_class_method :default_filename_for

    def self.default_content_type_for(category)
      category == "voice_comment" ? "audio/mpeg" : "image/png"
    end
    private_class_method :default_content_type_for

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
