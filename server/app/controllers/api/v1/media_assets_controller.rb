module Api
  module V1
    class MediaAssetsController < BaseController
      before_action :authenticate_user!

      # POST /api/v1/media_assets
      def create
        require_active_role!(User::MANAGER, User::TUTOR, User::PARENT)
        return if performed?

        uploaded_file = params[:file]
        if uploaded_file.blank?
          return render_error(code: "missing_file", message: "请先选择要上传的图片文件", status: :unprocessable_entity)
        end

        asset = Media::PrivateMediaUploader.call(
          user: current_user,
          access: current_access,
          uploaded_file: uploaded_file,
          category: params[:category],
          student_id: params[:student_id].presence,
          campus_id: params[:campus_id].presence
        )

        render json: {
          media_asset: {
            id: asset.id,
            category: asset.category,
            student_id: asset.student_id,
            campus_id: asset.campus_id,
            moderation_status: asset.moderation_status,
            storage_public: ActiveStorage::Blob.service.public?,
            filename: asset.file.filename.to_s,
            content_type: asset.file.content_type
          }
        }, status: :created
      rescue ActiveRecord::RecordNotFound
        render_error(code: "not_found", message: "未找到指定的学员或校区档案", status: :not_found)
      rescue Security::ContentModerationGuard::RejectedError => e
        render_error(code: "content_safety_rejected", message: e.message, status: :unprocessable_entity, details: { label: e.label })
      rescue ActiveRecord::RecordInvalid => e
        render_error(code: "invalid_media_asset", message: e.record.errors.full_messages.join("；"), status: :unprocessable_entity)
      end

      # GET /api/v1/media_assets/:id/signed_url
      def signed_url
        require_active_role!(User::MANAGER, User::TUTOR, User::PARENT)
        return if performed?

        asset = MediaAsset.includes(:student).find_by(id: params[:id])
        if asset.nil?
          return render_error(code: "not_found", message: "未找到对应的媒体资源", status: :not_found)
        end

        current_access.authorize_media!(asset)

        signed = asset.issue_signed_url
        render json: {
          media_asset_id: asset.id,
          storage_public: ActiveStorage::Blob.service.public?,
          signed_url: signed[:signed_url],
          expires_in_seconds: signed[:expires_in_seconds],
          expires_at: signed[:expires_at]
        }, status: :ok
      end
    end
  end
end
