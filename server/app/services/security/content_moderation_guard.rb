module Security
  # Reusable UGC content safety guard backed by WechatGateway.
  # Must execute before any database persistence or cloud storage upload.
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

    def self.verify_texts!(values:, user:, scene: SCENE_COMMENT)
      combined = Array(values).compact.map { |v| v.to_s.strip }.reject(&:empty?).join(" ")
      return { safe: true } if combined.empty?

      verify_text!(content: combined, user: user, scene: scene)
    end

    def self.verify_text!(content:, user:, scene: SCENE_COMMENT)
      text = content.to_s.strip
      return { safe: true } if text.empty?

      result = WechatGateway.check_text_safety(
        content: text,
        openid: user.wechat_openid.presence || "user_#{user.id}",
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

    def self.verify_image!(uploaded_file:, user:)
      bytes = read_file_bytes(uploaded_file)
      result = WechatGateway.check_image_safety(
        bytes: bytes,
        content_type: uploaded_file.content_type.presence || "application/octet-stream",
        filename: uploaded_file.original_filename.presence || "upload.bin",
        openid: user.wechat_openid.presence || "user_#{user.id}"
      )

      unless result[:safe]
        raise RejectedError.new(
          result[:detail].presence || "图片未通过微信内容安全检测，请更换后重试",
          label: result[:label]
        )
      end

      bytes
    end

    def self.read_file_bytes(uploaded_file)
      io = uploaded_file.respond_to?(:tempfile) ? uploaded_file.tempfile : uploaded_file
      io.rewind if io.respond_to?(:rewind)
      bytes = io.read.to_s.b
      io.rewind if io.respond_to?(:rewind)
      bytes
    end
    private_class_method :read_file_bytes
  end
end
