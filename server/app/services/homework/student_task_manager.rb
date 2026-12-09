module Homework
  # Deep domain module owning per-student daily homework boards:
  # merges synced SchoolClass HomeworkItems with student-level progress, exemptions,
  # personalized add-on tasks, stopwatch tracking, and real-time summary aggregation
  # consumed by both same-campus Tutors and Ticket 08 DailyReports.
  class StudentTaskManager
    class << self
      def fetch(access:, student_id:, homework_date: Date.current)
        student = load_and_authorize_student!(access: access, student_id: student_id)
        build_board_payload(student: student, homework_date: homework_date)
      end

      # Reusable summary entrypoint for DailyReport generation (Ticket 08) and dashboards.
      def daily_summary(student:, homework_date: Date.current)
        return empty_summary unless student&.in_care_on?(today: homework_date)

        _, items = assemble_items(student: student, homework_date: homework_date)
        compute_summary(items)
      end

      def add_custom_task!(access:, actor:, student_id:, homework_date:, subject:, title:, estimated_minutes: 15)
        student = load_and_authorize_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student, homework_date: homework_date)

        Security::ContentModerationGuard.verify_texts!(values: [ subject, title ], user: actor)
        minutes = parse_integer_in_range!(
          estimated_minutes.presence || 15,
          range: 1..180,
          code: "invalid_estimated_minutes",
          message: "预计耗时需在 1 至 180 分钟之间"
        )

        created = nil
        ActiveRecord::Base.transaction do
          next_pos = (StudentHomeworkTask.for_student_on(student.id, homework_date).maximum(:position) || 0) + 1
          created = StudentHomeworkTask.create!(
            campus_id: student.campus_id,
            student: student,
            homework_date: homework_date,
            task_kind: StudentHomeworkTask::KIND_CUSTOM,
            subject: subject,
            title: title,
            estimated_minutes: minutes,
            status: StudentHomeworkTask::STATUS_NOT_STARTED,
            exempt: false,
            duration_minutes: 0,
            position: next_pos,
            created_by_user: actor,
            updated_by_user: actor
          )
        end

        board = build_board_payload(student: student, homework_date: homework_date)
        board.merge(task: serialize_custom_task(created))
      end

      def remove_custom_task!(access:, actor:, student_id:, task_id:)
        student = load_and_authorize_student!(access: access, student_id: student_id)
        task = student.student_homework_tasks.find(task_id)
        ensure_in_care!(student: student, homework_date: task.homework_date)

        unless task.custom?
          raise DomainError.new(
            code: "cannot_delete_shared_task",
            message: "日校班级同步的共性作业不可直接删除，请改用“今日免做”豁免"
          )
        end

        homework_date = task.homework_date
        task.destroy!
        build_board_payload(student: student, homework_date: homework_date)
      end

      def update_progress!(access:, actor:, student_id:, homework_date:, task_id: nil, homework_item_id: nil, status: nil, duration_minutes: nil, exempt: nil)
        student = load_and_authorize_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student, homework_date: homework_date)

        task = resolve_or_materialize_task!(
          student: student,
          homework_date: homework_date,
          actor: actor,
          task_id: task_id,
          homework_item_id: homework_item_id
        )

        apply_progress_updates!(
          task: task,
          actor: actor,
          status: status,
          duration_minutes: duration_minutes,
          exempt: exempt
        )

        board = build_board_payload(student: student, homework_date: homework_date)
        serialized_task = board[:items].find { |entry| entry[:task_id] == task.id }
        board.merge(task: serialized_task)
      end

      def start_timer!(access:, actor:, student_id:, homework_date:, task_id: nil, homework_item_id: nil)
        student = load_and_authorize_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student, homework_date: homework_date)

        now = Time.current
        task = nil
        ActiveRecord::Base.transaction do
          task = resolve_or_materialize_task!(
            student: student,
            homework_date: homework_date,
            actor: actor,
            task_id: task_id,
            homework_item_id: homework_item_id
          )

          if task.exempt?
            raise DomainError.new(
              code: "task_exempt",
              message: "已标记“今日免做”的作业无需计时，请先恢复辅导状态"
            )
          end

          # Auto-stop any other running stopwatch for this student on the same date and bank its duration.
          StudentHomeworkTask
            .where(student_id: student.id, homework_date: homework_date)
            .running_timer
            .where.not(id: task.id)
            .find_each do |other_task|
              bank_running_timer!(task: other_task, actor: actor, now: now, mark_completed: false)
            end

          unless task.timer_running?
            attrs = { timer_started_at: now, updated_by_user: actor }
            if task.status == StudentHomeworkTask::STATUS_NOT_STARTED
              attrs[:status] = StudentHomeworkTask::STATUS_IN_PROGRESS
            end
            task.update!(attrs)
          end
        end

        board = build_board_payload(student: student, homework_date: homework_date)
        serialized_task = board[:items].find { |entry| entry[:task_id] == task.id }
        board.merge(task: serialized_task)
      end

      def stop_timer!(access:, actor:, student_id:, homework_date:, task_id: nil, homework_item_id: nil, mark_completed: false)
        student = load_and_authorize_student!(access: access, student_id: student_id)
        ensure_in_care!(student: student, homework_date: homework_date)

        now = Time.current
        task = nil
        banked = nil
        ActiveRecord::Base.transaction do
          task = resolve_or_materialize_task!(
            student: student,
            homework_date: homework_date,
            actor: actor,
            task_id: task_id,
            homework_item_id: homework_item_id
          )

          unless task.timer_running?
            raise DomainError.new(
              code: "timer_not_running",
              message: "该作业当前未处于秒表计时状态"
            )
          end

          banked = bank_running_timer!(
            task: task,
            actor: actor,
            now: now,
            mark_completed: ActiveModel::Type::Boolean.new.cast(mark_completed)
          )
        end

        board = build_board_payload(student: student, homework_date: homework_date)
        serialized_task = board[:items].find { |entry| entry[:task_id] == task.id }
        board.merge(
          task: serialized_task,
          elapsed_seconds: banked[:elapsed_seconds],
          added_minutes: banked[:added_minutes]
        )
      end

      private

      def load_and_authorize_student!(access:, student_id:)
        student = Student.includes(:campus, :school_class, :care_group).find(student_id)
        access.authorize_student!(student)
        student
      end

      def ensure_in_care!(student:, homework_date:)
        return if student.in_care_on?(today: homework_date)

        raise DomainError.new(
          code: "student_not_in_care",
          message: "该学员当前未处于在托状态，暂不可新建或更新当日作业辅导记录"
        )
      end

      def resolve_or_materialize_task!(student:, homework_date:, actor:, task_id:, homework_item_id:)
        if task_id.present?
          task = student.student_homework_tasks.find_by(id: task_id, homework_date: homework_date)
          if task.nil?
            raise DomainError.new(
              code: "task_not_found",
              message: "未找到该学员当日对应的作业任务",
              http_status: :not_found
            )
          end
          return task
        end

        if homework_item_id.blank?
          raise DomainError.new(
            code: "missing_task_reference",
            message: "请指定要更新的作业任务标识"
          )
        end

        item = HomeworkItem.includes(:school_homework_list).find_by(id: homework_item_id)
        list = item&.school_homework_list
        if item.nil? || list.nil? || list.school_class_id != student.school_class_id ||
            list.campus_id != student.campus_id || list.homework_date != homework_date
          raise DomainError.new(
            code: "homework_item_mismatch",
            message: "该作业条目不属于当前学员所属日校班级当日的学校作业清单"
          )
        end

        find_or_create_shared_task!(student: student, homework_date: homework_date, item: item, actor: actor)
      end

      def find_or_create_shared_task!(student:, homework_date:, item:, actor:)
        ActiveRecord::Base.transaction(requires_new: true) do
          StudentHomeworkTask.find_or_create_by!(
            student: student,
            homework_date: homework_date,
            homework_item: item
          ) do |record|
            record.campus_id = student.campus_id
            record.task_kind = StudentHomeworkTask::KIND_SHARED
            record.subject = item.subject
            record.title = item.title
            record.estimated_minutes = item.estimated_minutes
            record.status = StudentHomeworkTask::STATUS_NOT_STARTED
            record.exempt = false
            record.duration_minutes = 0
            record.position = item.position
            record.created_by_user = actor
            record.updated_by_user = actor
          end
        end
      rescue ActiveRecord::RecordNotUnique
        StudentHomeworkTask.find_by!(student: student, homework_date: homework_date, homework_item: item)
      end

      def apply_progress_updates!(task:, actor:, status:, duration_minutes:, exempt:)
        attrs = { updated_by_user: actor }

        unless exempt.nil?
          exempt_flag = ActiveModel::Type::Boolean.new.cast(exempt)
          if exempt_flag && task.custom?
            raise DomainError.new(
              code: "custom_task_cannot_exempt",
              message: "个性化加餐任务如需取消请直接移除，无需标记“今日免做”"
            )
          end
          attrs[:exempt] = exempt_flag
          attrs[:timer_started_at] = nil if exempt_flag
        end

        if status.present?
          status_str = status.to_s.strip
          unless StudentHomeworkTask::STATUSES.include?(status_str)
            raise DomainError.new(
              code: "invalid_task_status",
              message: "无效的作业完成状态，仅支持未开始、进行中、已完成或已订正"
            )
          end
          attrs[:status] = status_str
          attrs[:exempt] = false if exempt.nil? && task.exempt?
        end

        unless duration_minutes.nil?
          parsed_minutes = parse_integer_in_range!(
            duration_minutes,
            range: 0..StudentHomeworkTask::MAX_DURATION_MINUTES,
            code: "invalid_duration_minutes",
            message: "作业耗时需在 0 至 #{StudentHomeworkTask::MAX_DURATION_MINUTES} 分钟之间"
          )
          attrs[:duration_minutes] = parsed_minutes
          if status.blank? && parsed_minutes.positive? && task.status == StudentHomeworkTask::STATUS_NOT_STARTED
            attrs[:status] = StudentHomeworkTask::STATUS_IN_PROGRESS
          end
        end

        task.update!(attrs)
      end

      def bank_running_timer!(task:, actor:, now:, mark_completed:)
        elapsed_seconds = [ (now - task.timer_started_at).round, 1 ].max
        added_minutes = [ (elapsed_seconds / 60.0).ceil, 1 ].max
        next_duration = [ task.duration_minutes + added_minutes, StudentHomeworkTask::MAX_DURATION_MINUTES ].min

        attrs = {
          duration_minutes: next_duration,
          timer_started_at: nil,
          updated_by_user: actor
        }
        if mark_completed
          attrs[:status] = StudentHomeworkTask::STATUS_COMPLETED
        elsif task.status == StudentHomeworkTask::STATUS_NOT_STARTED
          attrs[:status] = StudentHomeworkTask::STATUS_IN_PROGRESS
        end

        task.update!(attrs)
        { elapsed_seconds: elapsed_seconds, added_minutes: added_minutes }
      end

      def parse_integer_in_range!(raw, range:, code:, message:)
        val = Integer(raw)
        raise DomainError.new(code: code, message: message) unless range.include?(val)

        val
      rescue ArgumentError, TypeError
        raise DomainError.new(code: code, message: message)
      end

      def build_board_payload(student:, homework_date:)
        active_sync = student.in_care_on?(today: homework_date)
        if active_sync
          list, items = assemble_items(student: student, homework_date: homework_date)
          summary = compute_summary(items)
        else
          list = nil
          items = []
          summary = empty_summary
        end

        {
          homework_date: homework_date.iso8601,
          student: {
            id: student.id,
            full_name: student.full_name,
            nickname: student.nickname,
            grade: student.grade,
            lifecycle_status: student.effective_lifecycle_status(today: homework_date),
            school_class_id: student.school_class_id,
            school_class_name: student.school_class.full_name,
            care_group_id: student.care_group_id,
            care_group_name: student.care_group.name
          },
          synced_active: active_sync,
          school_homework_list_id: list&.id,
          quick_duration_presets: StudentHomeworkTask::QUICK_DURATION_PRESETS,
          subject_presets: HomeworkItem::SUBJECT_PRESETS,
          summary: summary,
          items: items
        }
      end

      def assemble_items(student:, homework_date:)
        list = SchoolHomeworkList.for_student_on(student: student, date: homework_date)
        persisted = StudentHomeworkTask.for_student_on(student.id, homework_date).to_a
        shared_by_item_id = persisted.select(&:shared?).index_by(&:homework_item_id)
        custom_tasks = persisted.select(&:custom?)
        now = Time.current

        shared_views =
          if list
            list.homework_items.map do |item|
              serialize_shared_item(item: item, task: shared_by_item_id[item.id], now: now)
            end
          else
            []
          end

        custom_views = custom_tasks.map { |task| serialize_custom_task(task, now: now) }
        [ list, shared_views + custom_views ]
      end

      def serialize_shared_item(item:, task:, now: Time.current)
        exempt = task ? task.exempt? : false
        status = task ? task.status : StudentHomeworkTask::STATUS_NOT_STARTED
        duration = task ? task.duration_minutes : 0
        running = task ? task.timer_running? : false

        {
          id: item.id,
          task_key: "shared_#{item.id}",
          task_id: task&.id,
          homework_item_id: item.id,
          task_kind: StudentHomeworkTask::KIND_SHARED,
          subject: item.subject,
          title: item.title,
          estimated_minutes: item.estimated_minutes,
          position: item.position,
          source: item.source,
          status: status,
          status_label: exempt ? "今日免做" : StudentHomeworkTask::STATUS_LABELS.fetch(status, status),
          exempt: exempt,
          duration_minutes: duration,
          timer_running: running,
          timer_started_at: task&.timer_started_at&.iso8601,
          elapsed_seconds: task ? task.elapsed_seconds_at(now: now) : 0
        }
      end

      def serialize_custom_task(task, now: Time.current)
        {
          id: task.id,
          task_key: "custom_#{task.id}",
          task_id: task.id,
          homework_item_id: nil,
          task_kind: StudentHomeworkTask::KIND_CUSTOM,
          subject: task.subject,
          title: task.title,
          estimated_minutes: task.estimated_minutes,
          position: task.position,
          source: "custom",
          status: task.status,
          status_label: task.status_label,
          exempt: false,
          duration_minutes: task.duration_minutes,
          timer_running: task.timer_running?,
          timer_started_at: task.timer_started_at&.iso8601,
          elapsed_seconds: task.elapsed_seconds_at(now: now)
        }
      end

      def compute_summary(items)
        exempt_count = items.count { |i| i[:exempt] }
        active_items = items.reject { |i| i[:exempt] }
        completed_count = active_items.count { |i| StudentHomeworkTask::COMPLETED_STATUSES.include?(i[:status]) }
        corrected_count = active_items.count { |i| i[:status] == StudentHomeworkTask::STATUS_CORRECTED }
        in_progress_count = active_items.count { |i| i[:status] == StudentHomeworkTask::STATUS_IN_PROGRESS }
        not_started_count = active_items.count { |i| i[:status] == StudentHomeworkTask::STATUS_NOT_STARTED }
        custom_count = items.count { |i| i[:task_kind] == StudentHomeworkTask::KIND_CUSTOM }
        total_duration = active_items.sum { |i| i[:duration_minutes].to_i }
        total_count = active_items.size
        active_timer = active_items.find { |i| i[:timer_running] }

        {
          total_count: total_count,
          completed_count: completed_count,
          corrected_count: corrected_count,
          in_progress_count: in_progress_count,
          not_started_count: not_started_count,
          exempt_count: exempt_count,
          custom_count: custom_count,
          total_duration_minutes: total_duration,
          completion_rate_percent: total_count.zero? ? 0 : ((completed_count.to_f / total_count) * 100).round,
          active_timer_task_key: active_timer&.dig(:task_key)
        }
      end

      def empty_summary
        {
          total_count: 0,
          completed_count: 0,
          corrected_count: 0,
          in_progress_count: 0,
          not_started_count: 0,
          exempt_count: 0,
          custom_count: 0,
          total_duration_minutes: 0,
          completion_rate_percent: 0,
          active_timer_task_key: nil
        }
      end
    end
  end
end
