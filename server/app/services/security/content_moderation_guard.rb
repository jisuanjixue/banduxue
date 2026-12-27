module Security
  # Reusable UGC content safety guard backed by WechatGateway.
  # Must execute before any database persistence or cloud storage upload.
  #
  # Centralizes real staff `wechat_openid` resolution so background Solid Queue
  # jobs (including unattended scheduled tasks with `user: nil`) never pass invalid
  # synthetic openids to WeChat's live `msg_sec_check` v2 endpoint.
  class ContentModerationGuard
    SCENE_PROFILE = 1
    SCENE_COMMENT = 2
    SCENE_FORUM = 3
    SCENE_SOCIAL_LOG = 4

    class RejectedError < ::DomainError
      attr_reader :label

      def initialize(message, label: "risky_content")
        @label = label
        super(
          code: "content_safety_rejected",
          message: message,
          http_status: :unprocessable_entity,
          details: { label: label }
        )
      end
    end

    def self.verify_texts!(values:, user:, scene: SCENE_COMMENT, student: nil, campus_id: nil, allow_deferred_when_no_openid: false)
      combined = Array(values).compact.map { |v| v.to_s.strip }.reject(&:empty?).join(" ")
      return { safe: true } if combined.empty?

      verify_text!(
        content: combined,
        user: user,
        scene: scene,
        student: student,
        campus_id: campus_id,
        allow_deferred_when_no_openid: allow_deferred_when_no_openid
      )
    end

    def self.verify_text!(content:, user:, scene: SCENE_COMMENT, student: nil, campus_id: nil, allow_deferred_when_no_openid: false)
      text = content.to_s.strip
      return { safe: true } if text.empty?

      openid = resolve_openid(
        user: user,
        student: student,
        campus_id: campus_id,
        allow_deferred_when_no_openid: allow_deferred_when_no_openid
      )
      return { safe: true, deferred: true } if openid.nil?

      result = WechatGateway.check_text_safety(
        content: text,
        openid: openid,
        scene: scene
      )

      unless result[:safe]
        raise RejectedError.new(
          result[:detail].presence || "文本内容未通过微信内容安全检测，请修改后重试",
          label: result[:label]
        )
      end

      result
    end

    # Resolves a real WeChat `openid` for moderation in priority order:
    # 1) Explicit actor `user.wechat_openid`
    # 2) Student's CareGroup `lead_tutor_user.wechat_openid`
    # 3) Any active TutorAssignment user on the same Campus with a `wechat_openid`
    # 4) Campus-scoped active Manager / Brand Owner via Access::Scope (Brand Owners only if campus_id is nil)
    #
    # Returns `nil` when no real openid exists and `allow_deferred_when_no_openid` is enabled
    # under either `live` WeChat adapter or unattended (`user: nil`) background execution.
    def self.resolve_openid(user:, student: nil, campus_id: nil, allow_deferred_when_no_openid: false)
      real_openid = find_real_openid(user: user, student: student, campus_id: campus_id)
      return real_openid if real_openid.present?

      if allow_deferred_when_no_openid && (WechatGateway.adapter_name.to_s == "live" || user.nil?)
        return nil
      end

      return "user_#{user.id}" if user.present?

      nil
    end

    def self.read_uploaded_bytes(uploaded_file)
      io = uploaded_file.respond_to?(:tempfile) ? uploaded_file.tempfile : uploaded_file
      io.rewind if io.respond_to?(:rewind)
      bytes = io.read.to_s.b
      io.rewind if io.respond_to?(:rewind)
      bytes
    end

    def self.verify_image!(uploaded_file:, user:, student: nil, campus_id: nil)
      bytes = read_uploaded_bytes(uploaded_file)
      openid = resolve_openid(
        user: user,
        student: student,
        campus_id: campus_id,
        allow_deferred_when_no_openid: false
      )
      result = WechatGateway.check_image_safety(
        bytes: bytes,
        content_type: uploaded_file.content_type.presence || "application/octet-stream",
        filename: uploaded_file.original_filename.presence || "upload.bin",
        openid: openid
      )

      unless result[:safe]
        raise RejectedError.new(
          result[:detail].presence || "图片未通过微信内容安全检测，请更换后重试",
          label: result[:label]
        )
      end

      bytes
    end

    def self.find_real_openid(user:, student:, campus_id:)
      return user.wechat_openid if user&.wechat_openid.present?

      lead_tutor = student&.care_group&.lead_tutor_user
      return lead_tutor.wechat_openid if lead_tutor&.wechat_openid.present?

      effective_campus_id = campus_id || student&.campus_id
      if effective_campus_id.present?
        campus_openid = User.joins(:tutor_assignments)
          .where(tutor_assignments: { campus_id: effective_campus_id, active: true })
          .where.not(wechat_openid: [ nil, "" ])
          .pick(:wechat_openid)
        return campus_openid if campus_openid.present?
      end

      manager_scope =
        if effective_campus_id.present?
          Access::Scope.managers_for_campus(effective_campus_id)
        else
          Access::Scope.brand_owners
        end

      # Include :id in SELECT DISTINCT so PostgreSQL accepts the scope's ORDER BY users.id.
      manager_scope
        .where.not(wechat_openid: [ nil, "" ])
        .pick(:id, :wechat_openid)
        &.last
    end
    private_class_method :find_real_openid
  end
end
