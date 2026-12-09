module Api
  module V1
    module Tutor
      # Exposes the daily student homework board (synced SchoolClass items + custom tasks,
      # exemptions, 4-state status, quick durations, and stopwatch tracking).
      class StudentHomeworksController < Api::V1::Tutor::BaseController
        # GET /api/v1/tutor/students/:student_id/homework
        def show
          homework_date = parse_date_param(params[:date] || params[:homework_date])
          payload = Homework::StudentTaskManager.fetch(
            access: current_access,
            student_id: params[:student_id],
            homework_date: homework_date
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/tutor/students/:student_id/homework/custom_tasks
        def create_custom_task
          homework_date = parse_date_param(params[:homework_date] || params[:date])
          payload = Homework::StudentTaskManager.add_custom_task!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            homework_date: homework_date,
            subject: params[:subject],
            title: params[:title],
            estimated_minutes: params[:estimated_minutes]
          )
          render json: payload, status: :created
        end

        # DELETE /api/v1/tutor/students/:student_id/homework/custom_tasks/:id
        def destroy_custom_task
          payload = Homework::StudentTaskManager.remove_custom_task!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            task_id: params[:id]
          )
          render json: payload, status: :ok
        end

        # PATCH /api/v1/tutor/students/:student_id/homework/progress
        def update_progress
          homework_date = parse_date_param(params[:homework_date] || params[:date])
          payload = Homework::StudentTaskManager.update_progress!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            homework_date: homework_date,
            task_id: params[:task_id].presence,
            homework_item_id: params[:homework_item_id].presence,
            status: params[:status].presence,
            duration_minutes: params.key?(:duration_minutes) ? params[:duration_minutes] : nil,
            exempt: params.key?(:exempt) ? params[:exempt] : nil
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/tutor/students/:student_id/homework/timer/start
        def start_timer
          homework_date = parse_date_param(params[:homework_date] || params[:date])
          payload = Homework::StudentTaskManager.start_timer!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            homework_date: homework_date,
            task_id: params[:task_id].presence,
            homework_item_id: params[:homework_item_id].presence
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/tutor/students/:student_id/homework/timer/stop
        def stop_timer
          homework_date = parse_date_param(params[:homework_date] || params[:date])
          payload = Homework::StudentTaskManager.stop_timer!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            homework_date: homework_date,
            task_id: params[:task_id].presence,
            homework_item_id: params[:homework_item_id].presence,
            mark_completed: params[:mark_completed]
          )
          render json: payload, status: :ok
        end

        private

        def parse_date_param(raw)
          Input::IsoDate.parse!(
            raw,
            default: Date.current,
            message: "作业日期格式无效，请使用 YYYY-MM-DD 格式"
          )
        end
      end
    end
  end
end
