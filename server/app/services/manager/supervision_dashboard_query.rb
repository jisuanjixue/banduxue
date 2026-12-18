module Manager
  # Deep read-model query powering Manager Tab 1 ("督办看板"):
  # - Aggregates store-wide ("全部校区") or single-campus attendance & DailyReport KPIs
  # - Computes per-CareGroup DailyReport completion progress with responsible tutors
  # - Builds actionable "防漏发督办：已签到但未发日报" and "家长未读回执跟进" lists
  # - Supports both live today supervision and historical date lookups with zero N+1 queries
  class SupervisionDashboardQuery
    Entry = Data.define(:student, :state, :report, :campus_id, :care_group_id)

    UNSENT_STATUS_PRIORITY = {
      DailyReport::STATUS_AI_FALLBACK => 0,
      DailyReport::STATUS_READY_FOR_REVIEW => 1,
      DailyReport::STATUS_AI_GENERATING => 2,
      DailyReport::STATUS_COLLECTING => 3,
      nil => 4
    }.freeze

    ALLOWED_PERIOD_DAYS = Manager::LearningLoopSnapshot::ALLOWED_PERIOD_DAYS
    DEFAULT_PERIOD_DAYS = Manager::LearningLoopSnapshot::DEFAULT_PERIOD_DAYS

    def self.call(access: nil, campus_id: nil, care_group_id: nil, date: nil, period_days: nil, today: Date.current)
      new(
        access: access,
        campus_id: campus_id,
        care_group_id: care_group_id,
        date: date,
        period_days: period_days,
        today: today
      ).call
    end

    def initialize(access:, campus_id:, care_group_id:, date:, period_days:, today:)
      @access = access
      @raw_campus_id = campus_id
      @raw_care_group_id = care_group_id
      @today = today
      @target_date = Input::IsoDate.parse!(
        date,
        default: today,
        code: "invalid_dashboard_date",
        message: "查询日期格式无效，请使用 YYYY-MM-DD 格式"
      )
      @period_days = Manager::LearningLoopSnapshot.normalize_period_days!(period_days)
    end

    def call
      campuses = (@access ? @access.campuses : Campus.ordered).to_a

      raw_campus = @raw_campus_id.to_s.strip
      if raw_campus.present? && raw_campus != "all"
        @access&.authorize_campus!(raw_campus.to_i, message: "当前管理员仅可查看获授权校区的督办与运营指标")
      end

      selected_campus = resolve_record!(campuses, @raw_campus_id, "所选校区不存在")
      scoped_campus_ids = selected_campus ? [ selected_campus.id ] : campuses.map(&:id)
      is_brand_owner = @access.nil? || @access.brand_owner?

      care_groups_scope = CareGroup.includes(:campus, :lead_tutor_user).ordered
      care_groups_scope = scoped_campus_ids.any? ? care_groups_scope.where(campus_id: scoped_campus_ids) : care_groups_scope.none
      care_groups = care_groups_scope.to_a
      care_groups_by_id = care_groups.index_by(&:id)

      raw_group = @raw_care_group_id.to_s.strip
      if @access && raw_group.present? && raw_group != "all"
        existing_group = CareGroup.find_by(id: raw_group.to_i)
        if existing_group.present? && !@access.campus_allowed?(existing_group.campus_id)
          @access.authorize_care_group!(existing_group.id)
        end
      end

      selected_group = resolve_record!(care_groups, @raw_care_group_id, "所选晚托组不存在或不属于当前校区")
      tutors_by_group = CareGroup.responsible_tutors_by_group_id(care_groups)

      cohort_students = load_cohort_students(campus_ids: scoped_campus_ids)
      student_ids = cohort_students.map(&:id)

      states_by_student = Attendance::DailyState.load_batch(
        students: cohort_students,
        date: @target_date,
        today: @today
      )
      reports_by_student = DailyReport
        .includes(:operator_user, :sent_by_user)
        .where(student_id: student_ids, report_date: @target_date)
        .index_by(&:student_id)

      all_entries = cohort_students.filter_map do |student|
        state = states_by_student.fetch(student.id)
        record = state.attendance_record
        report = reports_by_student[student.id]
        effective_campus_id = historical_date? ? (record&.campus_id || report&.campus_id || student.campus_id) : student.campus_id
        next unless scoped_campus_ids.include?(effective_campus_id)

        effective_group_id = historical_date? ? (record&.care_group_id || report&.care_group_id || student.care_group_id) : student.care_group_id

        Entry.new(
          student: student,
          state: state,
          report: report,
          campus_id: effective_campus_id,
          care_group_id: effective_group_id
        )
      end

      entries_by_group_id = all_entries.group_by(&:care_group_id)
      care_group_rows = build_care_group_rows(
        care_groups: care_groups,
        entries_by_group_id: entries_by_group_id,
        tutors_by_group: tutors_by_group
      )

      scoped_entries =
        if selected_group
          entries_by_group_id.fetch(selected_group.id, [])
        else
          all_entries
        end

      summary = build_summary(scoped_entries)
      unsent_list = build_unsent_list(
        scoped_entries,
        care_groups_by_id: care_groups_by_id,
        tutors_by_group: tutors_by_group
      )
      unread_list = build_unread_list(
        scoped_entries,
        care_groups_by_id: care_groups_by_id,
        tutors_by_group: tutors_by_group
      )

      loop_snapshot = Manager::LearningLoopSnapshot.fetch(
        campuses: campuses,
        scoped_campus_ids: scoped_campus_ids,
        target_date: @target_date,
        period_days: @period_days,
        care_group_id: selected_group&.id
      )
      learning_loop_metrics = loop_snapshot.learning_loop_metrics
      campus_comparisons = loop_snapshot.campus_comparisons

      resolved_campus_name =
        if selected_campus
          selected_campus.name
        elsif !is_brand_owner && campuses.size == 1
          campuses.first.name
        else
          "全部校区"
        end

      {
        report_date: @target_date.iso8601,
        period_days: @period_days,
        is_today: @target_date == @today,
        scope_mode: is_brand_owner ? "brand_owner" : "campus_manager",
        can_view_all_campuses: is_brand_owner || campuses.size > 1,
        selected_campus_id: selected_campus&.id,
        selected_campus_name: resolved_campus_name,
        selected_care_group_id: selected_group&.id,
        selected_care_group_name: selected_group&.name,
        campuses: campuses.map { |c| { id: c.id, name: c.name } },
        summary: summary,
        learning_loop_metrics: learning_loop_metrics,
        campus_comparisons: campus_comparisons,
        care_groups: care_group_rows,
        unsent_arrived_students: unsent_list,
        unread_sent_reports: unread_list
      }
    end

    private

    def historical_date?
      @target_date < @today
    end

    def resolve_record!(collection, raw_id, not_found_message)
      raw = raw_id.to_s.strip
      return nil if raw.blank? || raw == "all"

      record = collection.find { |item| item.id == raw.to_i }
      return record if record

      raise ActiveRecord::RecordNotFound, not_found_message
    end

    def load_cohort_students(campus_ids:)
      return [] if campus_ids.empty?

      base = Student.where(campus_id: campus_ids)

      relation =
        if !historical_date?
          base.in_care(today: @target_date)
        else
          active_ids = base.active_on_historical_date(@target_date).pluck(:id)

          attendance_scope = AttendanceRecord.where(attendance_date: @target_date, campus_id: campus_ids)
          report_scope = DailyReport.where(report_date: @target_date, campus_id: campus_ids)
          leave_scope = LeaveRequest.active.where(attendance_date: @target_date, student_id: base.select(:id))

          activity_ids =
            attendance_scope.pluck(:student_id) +
            leave_scope.pluck(:student_id) +
            report_scope.pluck(:student_id)

          Student.where(id: (active_ids + activity_ids).uniq)
        end

      relation
        .includes(:campus, :school_class, :care_group, :parent_student_bindings)
        .order(campus_id: :asc, care_group_id: :asc, id: :asc)
        .to_a
    end

    def build_summary(entries)
      attendance_tally = Attendance::DailyState.summarize(entries.map(&:state))
      total_in_care = attendance_tally[:total_in_care]
      in_campus_count = attendance_tally[:arrived_count]
      departed_count = attendance_tally[:departed_count]
      arrived_count = in_campus_count + departed_count

      sent_entries = entries.select { |e| e.report&.sent? }
      unsent_arrived_count = entries.count { |e| e.state.locked_by_arrival? && !e.report&.sent? }
      expected_report_count = entries.count { |e| e.state.locked_by_arrival? || e.report&.sent? }
      sent_report_count = sent_entries.size
      parent_read_count = sent_entries.count { |e| e.report.parent_read? }
      unread_report_count = sent_report_count - parent_read_count

      {
        total_in_care: total_in_care,
        pending_count: attendance_tally[:pending_count],
        leave_count: attendance_tally[:leave_count],
        arrived_count: arrived_count,
        in_campus_count: in_campus_count,
        departed_count: departed_count,
        expected_report_count: expected_report_count,
        sent_report_count: sent_report_count,
        unsent_report_count: unsent_arrived_count,
        parent_read_count: parent_read_count,
        unread_report_count: unread_report_count,
        attendance_rate_percent: percent(arrived_count, total_in_care),
        report_send_rate_percent: percent(sent_report_count, expected_report_count),
        parent_read_rate_percent: percent(parent_read_count, sent_report_count)
      }
    end

    def build_care_group_rows(care_groups:, entries_by_group_id:, tutors_by_group:)
      rows = care_groups.map do |group|
        group_entries = entries_by_group_id.fetch(group.id, [])
        stats = build_summary(group_entries)
        tutors = tutors_by_group.fetch(group.id, [])

        {
          care_group_id: group.id,
          care_group_name: group.name,
          grade_band_description: group.grade_band_description,
          campus_id: group.campus_id,
          campus_name: group.campus.name,
          responsible_tutors: tutors,
          responsible_tutor_names_label: CareGroup.format_tutor_names(tutors),
          total_in_care: stats[:total_in_care],
          arrived_count: stats[:arrived_count],
          leave_count: stats[:leave_count],
          departed_count: stats[:departed_count],
          expected_report_count: stats[:expected_report_count],
          sent_report_count: stats[:sent_report_count],
          unsent_report_count: stats[:unsent_report_count],
          parent_read_count: stats[:parent_read_count],
          unread_report_count: stats[:unread_report_count],
          report_send_rate_percent: stats[:report_send_rate_percent],
          parent_read_rate_percent: stats[:parent_read_rate_percent],
          is_lagging: stats[:unsent_report_count] > 0
        }
      end

      # Surface lagging care groups (with unsent reports) first, sorted by lowest send rate first.
      rows.sort_by do |row|
        bucket =
          if row[:unsent_report_count] > 0
            0
          elsif row[:expected_report_count] > 0
            1
          else
            2
          end
        [ bucket, row[:report_send_rate_percent], row[:campus_id], row[:care_group_id] ]
      end
    end

    def build_unsent_list(entries, care_groups_by_id:, tutors_by_group:)
      unsent = entries.select { |e| e.state.locked_by_arrival? && !e.report&.sent? }
      unsent.sort_by! do |entry|
        [
          UNSENT_STATUS_PRIORITY.fetch(entry.report&.status, 5),
          entry.campus_id,
          entry.care_group_id,
          entry.student.id
        ]
      end

      unsent.map do |entry|
        record = entry.state.attendance_record
        report = entry.report

        student_common_fields(entry, care_groups_by_id: care_groups_by_id, tutors_by_group: tutors_by_group).merge(
          attendance_status: entry.state.status,
          attendance_status_label: entry.state.status_label,
          arrived_at_label: Display::Formatting.time_hhmm(record&.arrived_at),
          departed_at_label: Display::Formatting.time_hhmm(record&.departed_at),
          daily_report_id: report&.id,
          daily_report_status: report&.status,
          daily_report_status_label: DailyReport.status_label_for(report&.status),
          ai_fallback: report&.ai_fallback? || false,
          operator_name: report ? Display::Formatting.user_name(report.operator_user, fallback: "辅导老师") : nil,
          can_proxy_send: entry.student.in_care_on?(today: @today)
        )
      end
    end

    def build_unread_list(entries, care_groups_by_id:, tutors_by_group:)
      unread = entries.select { |e| e.report&.sent? && !e.report.parent_read? }
      unread.sort_by! do |entry|
        [ entry.report.sent_at || Time.at(0), entry.report.id ]
      end

      unread.map do |entry|
        report = entry.report
        bound_count = entry.student.parent_student_bindings.size

        student_common_fields(entry, care_groups_by_id: care_groups_by_id, tutors_by_group: tutors_by_group).merge(
          daily_report_id: report.id,
          sent_at: report.sent_at&.iso8601,
          sent_at_label: Display::Formatting.time_hhmm(report.sent_at),
          sent_by_name: Display::Formatting.user_name(report.sent_by_user, fallback: "辅导老师"),
          bound_parent_count: bound_count,
          has_bound_parents: bound_count > 0
        )
      end
    end

    def student_common_fields(entry, care_groups_by_id:, tutors_by_group:)
      student = entry.student
      group = care_groups_by_id[entry.care_group_id] || student.care_group
      tutors = tutors_by_group.fetch(entry.care_group_id, [])
      brief = Students::Serializer.brief(student, today: @today)

      brief.slice(:full_name, :nickname, :grade, :school_class_name).merge(
        student_id: brief[:id],
        campus_id: group.campus_id,
        campus_name: group.campus.name,
        care_group_id: group.id,
        care_group_name: group.name,
        responsible_tutors: tutors,
        responsible_tutor_names_label: CareGroup.format_tutor_names(tutors)
      )
    end

    def percent(numerator, denominator)
      return 0 if denominator <= 0

      ((numerator * 100.0) / denominator).round
    end
  end
end
