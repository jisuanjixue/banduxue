module Api
  module V1
    module Tutor
      # Manages SchoolClass-level daily shared SchoolHomeworkLists (manual quick-add,
      # AI photo OCR draft extraction with 15s fallback, full draft confirmation, and item removal).
      class SchoolHomeworkListsController < Api::V1::Tutor::BaseController
        # GET /api/v1/tutor/school_homework_lists
        def index
          homework_date = parse_date_param(params[:date] || params[:homework_date])
          payload = Homework::SchoolListManager.fetch(
            access: current_access,
            school_class_id: params[:school_class_id].presence,
            homework_date: homework_date
          )
          render json: payload, status: :ok
        end

        # PUT /api/v1/tutor/school_homework_lists
        def upsert
          homework_date = parse_date_param(params[:homework_date] || params[:date])
          payload = Homework::SchoolListManager.save_list!(
            access: current_access,
            actor: current_user,
            school_class_id: params[:school_class_id],
            homework_date: homework_date,
            items: params[:items],
            mode: params[:mode].presence || "replace",
            source_media_asset_id: params[:source_media_asset_id].presence
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/tutor/school_homework_lists/parse_photo
        def parse_photo
          homework_date = parse_date_param(params[:homework_date] || params[:date])
          payload = Homework::NoticePhotoParser.call(
            access: current_access,
            actor: current_user,
            school_class_id: params[:school_class_id],
            homework_date: homework_date,
            uploaded_file: params[:file]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/tutor/school_homework_lists/items
        def add_item
          homework_date = parse_date_param(params[:homework_date] || params[:date])
          payload = Homework::SchoolListManager.add_item!(
            access: current_access,
            actor: current_user,
            school_class_id: params[:school_class_id],
            homework_date: homework_date,
            subject: params[:subject],
            title: params[:title],
            estimated_minutes: params[:estimated_minutes]
          )
          render json: payload, status: :created
        end

        # DELETE /api/v1/tutor/school_homework_lists/items/:id
        def destroy_item
          payload = Homework::SchoolListManager.remove_item!(
            access: current_access,
            actor: current_user,
            item_id: params[:id]
          )
          render json: payload, status: :ok
        end

        private

        def parse_date_param(raw)
          Input::IsoDate.parse!(raw, default: Date.current, message: "作业日期格式无效，请使用 YYYY-MM-DD 格式")
        end
      end
    end
  end
end
