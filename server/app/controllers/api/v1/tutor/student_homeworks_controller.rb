module Api
  module V1
    module Tutor
      # Exposes the daily school homework items automatically synchronized to an in_care student
      # from their SchoolClass (extended in Ticket 07 with custom tasks and duration tracking).
      class StudentHomeworksController < Api::V1::Tutor::BaseController
        # GET /api/v1/tutor/students/:student_id/homework
        def show
          homework_date = Input::IsoDate.parse!(
            params[:date],
            default: Date.current,
            message: "作业日期格式无效，请使用 YYYY-MM-DD 格式"
          )
          payload = Homework::SchoolListManager.student_homework(
            access: current_access,
            student_id: params[:student_id],
            homework_date: homework_date
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
