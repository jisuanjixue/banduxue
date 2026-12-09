require "stringio"

module Media
  # Validates uploaded image content through WechatGateway BEFORE persisting
  # the MediaAsset record or ActiveStorage::Blob into private object storage.
  class PrivateMediaUploader
    def self.call(user:, uploaded_file:, category: "general", owner_user: nil)
      bytes = Security::ContentModerationGuard.verify_image!(
        uploaded_file: uploaded_file,
        user: user
      )

      ActiveRecord::Base.transaction do
        asset = MediaAsset.create!(
          uploaded_by: user,
          owner_user: owner_user || user,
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
  end
end
