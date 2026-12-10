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
            storage_public: MediaAsset.storage_public?,
            filename: asset.file.filename.to_s,
            content_type: asset.file.content_type
          }
        }, status: :created
      end

      # GET /api/v1/media_assets/:id/signed_url
      def signed_url
        require_active_role!(User::MANAGER, User::TUTOR, User::PARENT, User::GUEST)
        return if performed?

        asset = MediaAsset.includes(:student).find_by(id: params[:id])
        if current_active_role == User::GUEST
          # Prevent guest ID-enumeration leaks: both nonexistent and unauthorized IDs return 403.
          unless asset.present? && current_access.media_accessible?(asset)
            return render_error(
              code: "guest_access_denied",
              message: "当前为访客视角，暂无权访问校区内部媒体资源",
              status: :forbidden
            )
          end
        elsif asset.nil?
          return render_error(code: "not_found", message: "未找到对应的媒体资源", status: :not_found)
        else
          current_access.authorize_media!(asset)
        end

        payload = asset.signed_payload
        raise ActiveRecord::RecordNotFound, "媒体文件不存在" if payload.nil?

        render json: payload, status: :ok
      end
    end
  end
end
