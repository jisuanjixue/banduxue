module Api
  module V1
    module Tutor
      # Thin HTTP adapter delegating all SchoolClass daily SchoolHomeworkList operations
      # (overview, OCR notice-photo draft extraction, batch confirmation, quick-add, and removal)
      # to the single deep module `Homework::SchoolListManager`.
      class SchoolHomeworkListsController < Api::V1::Tutor::BaseController
        # GET /api/v1/tutor/school_homework_lists
        def index
          render json: Homework::SchoolListManager.fetch(
            access: current_access,
            school_class_id: params[:school_class_id],
            homework_date: params[:date] || params[:homework_date]
          ), status: :ok
        end

        # PUT /api/v1/tutor/school_homework_lists
        def upsert
          render json: Homework::SchoolListManager.save_list!(
            access: current_access,
            school_class_id: params[:school_class_id],
            homework_date: params[:homework_date] || params[:date],
            items: params[:items],
            mode: params[:mode],
            source_media_asset_id: params[:source_media_asset_id]
          ), status: :ok
        end

        # POST /api/v1/tutor/school_homework_lists/parse_photo
        def parse_photo
          render json: Homework::SchoolListManager.parse_photo!(
            access: current_access,
            school_class_id: params[:school_class_id],
            homework_date: params[:homework_date] || params[:date],
            uploaded_file: params[:file]
          ), status: :ok
        end

        # POST /api/v1/tutor/school_homework_lists/items
        def add_item
          render json: Homework::SchoolListManager.add_item!(
            access: current_access,
            school_class_id: params[:school_class_id],
            homework_date: params[:homework_date] || params[:date],
            subject: params[:subject],
            title: params[:title],
            estimated_minutes: params[:estimated_minutes]
          ), status: :created
        end

        # DELETE /api/v1/tutor/school_homework_lists/items/:id
        def destroy_item
          render json: Homework::SchoolListManager.remove_item!(
            access: current_access,
            item_id: params[:id]
          ), status: :ok
        end
      end
    end
  end
end
