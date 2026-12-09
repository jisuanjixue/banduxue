module Manager
  # Deep read-model query powering Manager Tab 1 ("督办看板"):
  # - Aggregates store-wide ("全部校区") or single-campus attendance & DailyReport KPIs
  # - Computes per-CareGroup DailyReport completion progress with responsible tutors
  # - Builds actionable "防漏发督办：已签到但未发日报" and "家长未读回执跟进" lists
  # - Supports both live today supervision and historical date lookups with zero N+1 queries
  class SupervisionDashboardQuery
    UNSENT_STATUS_PRIORITY = {
      DailyReport::STATUS_AI_FALLBACK => 0,
      DailyReport::STATUS_READY_FOR_REVIEW => 1,
      DailyReport::STATUS_AI_GENERATING => 2,
      DailyReport::STATUS_COLLECTING => 3,
      nil => 4
    }.freeze

    def self.call(campus_id: nil, care_group_id: nil, date: nil, today: Date.current)
      new(
        campus_id: campus_id,
        care_group_id: care_group_id,
        date: date,
        today: today
      ).call
    end

    def initialize(campus_id:, care_group_id:, date:, today:)
      @raw_campus_id = campus_id
      @raw_care_group_id = care_group_id
      @today = today
      @target_date = Input::IsoDate.parse!(
        date,
        default: today,
        code: "invalid_dashboard_date",
        message: "查询日期格式无效，请使用 YYYY-MM-DD 格式"
      )
    end

    def call
      campuses = Campus.ordered.to_a
      selected_campus = resolve_campus!(campuses)

      all_campus_groups = CareGroup
        .includes(:campus, :lead_tutor_user)
        .ordered
      all_campus_groups = all_campus_groups.where(campus_id: selected_campus.id) if selected_campus
      care_groups = all_campus_groups.to_a

      selected_group = resolve_care_group!(care_groups)
      tutors_by_group = load_responsible_tutors(care_groups)

      # Load all cohort students for the selected campus (for care_group progress bars)
      campus_students = load_cohort_students(campus: selected_campus)
      student_ids = campus_students.map(&:id)

      records_by_student = AttendanceRecord
        .includes(:arrived_by_user, :departed_by_user)
        .where(student_id: student_ids, attendance_date: @target_date)
        .index_by(&:student_id)
      leaves_by_student = LeaveRequest
        .active
        .where(student_id: student_ids, attendance_date: @target_date)
        .index_by(&:student_id)
      reports_by_student = DailyReport
        .includes(:operator_user, :sent_by_user)
        .where(student_id: student_ids, report_date: @target_date)
        .index_by(&:student_id)

      all_entries = campus_students.map do |student|
        state = Attendance::DailyState.new(
          student: student,
          date: @target_date,
          today: @today,
          attendance_record: records_by_student[student.id],
          active_leave: leaves_by_student[student.id]
        )
        {
          student: student,
          state: state,
          report: reports_by_student[student.id]
        }
      end

      # Care-group progress bars reflect the selected campus (so manager can tap between groups)
      entries_by_group_id = all_entries.group_by { |e| e[:student].care_group_id }
      care_group_rows = build_care_group_rows(
        care_groups: care_groups,
        entries_by_group_id: entries_by_group_id,
        tutors_by_group: tutors_by_group
      )

      # KPIs and actionable supervision lists respect optional care_group_id drill-down
      scoped_entries =
        if selected_group
          entries_by_group_id.fetch(selected_group.id, [])
        else
          all_entries
        end

      summary = build_summary(scoped_entries)
      unsent_list = build_unsent_list(scoped_entries, tutors_by_group: tutors_by_group)
      unread_list = build_unread_list(scoped_entries, tutors_by_group: tutors_by_group)

      {
        report_date: @target_date.iso8601,
        is_today: @target_date == @today,
        selected_campus_id: selected_campus&.id,
        selected_campus_name: selected_campus ? selected_campus.name : "全部校区",
        selected_care_group_id: selected_group&.id,
        selected_care_group_name: selected_group&.name,
        campuses: campuses.map { |c| { id: c.id, name: c.name } },
        summary: summary,
        care_groups: care_group_rows,
        unsent_arrived_students: unsent_list,
        unread_sent_reports: unread_list
      }
    end

    private

    def resolve_campus!(campuses)
      raw = @raw_campus_id.to_s.strip
      return nil if raw.blank? || raw == "all"

      campus = campuses.find { |c| c.id == raw.to_i }
      return campus if campus

      raise ActiveRecord::RecordNotFound, "所选校区不存在"
    end

    def resolve_care_group!(care_groups)
      raw = @raw_care_group_id.to_s.strip
      return nil if raw.blank? || raw == "all"

      group = care_groups.find { |g| g.id == raw.to_i }
      return group if group

      raise ActiveRecord::RecordNotFound, "所选晚托组不存在或不属于当前校区"
    end

    def load_cohort_students(campus:)
      base = Student.all
      base = base.where(campus_id: campus.id) if campus

      relation =
        if @target_date >= @today
          base.in_care(today: @target_date)
        else
          scoped_ids = base.select(:id)
          active_ids = base
            .where.not(lifecycle_status: Student::ARCHIVED)
            .where("care_expires_on >= ?", @target_date)
            .pluck(:id)
          activity_ids =
            AttendanceRecord.where(student_id: scoped_ids, attendance_date: @target_date).pluck(:student_id) +
            LeaveRequest.active.where(student_id: scoped_ids, attendance_date: @target_date).pluck(:student_id) +
            DailyReport.where(student_id: scoped_ids, report_date: @target_date).pluck(:student_id)

          Student.where(id: (active_ids + activity_ids).uniq)
        end

      relation
        .includes(:campus, :school_class, :care_group, :parent_student_bindings)
        .order(campus_id: :asc, care_group_id: :asc, id: :asc)
        .to_a
    end

    def load_responsible_tutors(care_groups)
      group_ids = care_groups.map(&:id)
      assignments_by_group = TutorAssignment
        .active
        .includes(:user)
        .where(care_group_id: group_ids)
        .ordered
        .group_by(&:care_group_id)

      care_groups.each_with_object({}) do |group, map|
        tutors = []
        seen_user_ids = {}

        if group.lead_tutor_user.present?
          seen_user_ids[group.lead_tutor_user_id] = true
          tutors << {
            id: group.lead_tutor_user_id,
            display_name: Attendance::DailyState.user_name(group.lead_tutor_user, fallback: "辅导老师"),
            is_lead: true
          }
        end

        assignments_by_group.fetch(group.id, []).each do |assignment|
          next if assignment.user_id.present? && seen_user_ids[assignment.user_id]

          seen_user_ids[assignment.user_id] = true if assignment.user_id.present?
          name = assignment.tutor_name.presence ||
            Attendance::DailyState.user_name(assignment.user, fallback: "辅导老师")
          tutors << {
            id: assignment.user_id,
            display_name: name,
            is_lead: false
          }
        end

        map[group.id] = tutors
      end
    end

    def build_summary(entries)
      total_in_care = entries.size
      pending_count = entries.count { |e| e[:state].status == Attendance::DailyState::STATUS_PENDING }
      leave_count = entries.count { |e| e[:state].status == Attendance::DailyState::STATUS_LEAVE }
      in_campus_count = entries.count { |e| e[:state].status == Attendance::DailyState::STATUS_ARRIVED }
      departed_count = entries.count { |e| e[:state].status == Attendance::DailyState::STATUS_DEPARTED }
      arrived_count = in_campus_count + departed_count

      sent_entries = entries.select { |e| e[:report]&.sent? }
      unsent_arrived_count = entries.count { |e| arrived_entry?(e) && !e[:report]&.sent? }
      expected_report_count = entries.count { |e| arrived_entry?(e) || e[:report]&.sent? }
      sent_report_count = sent_entries.size
      parent_read_count = sent_entries.count { |e| e[:report].parent_read? }
      unread_report_count = sent_report_count - parent_read_count

      {
        total_in_care: total_in_care,
        pending_count: pending_count,
        leave_count: leave_count,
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
          responsible_tutor_names_label: tutor_names_label(tutors),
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

    def build_unsent_list(entries, tutors_by_group:)
      unsent = entries.select { |e| arrived_entry?(e) && !e[:report]&.sent? }
      unsent.sort_by! do |entry|
        status = entry[:report]&.status
        [
          UNSENT_STATUS_PRIORITY.fetch(status, 5),
          entry[:student].campus_id,
          entry[:student].care_group_id,
          entry[:student].id
        ]
      end

      unsent.map do |entry|
        student = entry[:student]
        state = entry[:state]
        report = entry[:report]
        record = state.attendance_record
        tutors = tutors_by_group.fetch(student.care_group_id, [])

        {
          student_id: student.id,
          full_name: student.full_name,
          nickname: student.nickname,
          grade: student.grade,
          campus_id: student.campus_id,
          campus_name: student.campus.name,
          care_group_id: student.care_group_id,
          care_group_name: student.care_group.name,
          school_class_name: student.school_class.full_name,
          attendance_status: state.status,
          attendance_status_label: state.status_label,
          arrived_at_label: Attendance::DailyState.format_time_label(record&.arrived_at),
          departed_at_label: Attendance::DailyState.format_time_label(record&.departed_at),
          daily_report_id: report&.id,
          daily_report_status: report&.status,
          daily_report_status_label: DailyReport.status_label_for(report&.status),
          ai_fallback: report&.ai_fallback? || false,
          operator_name: report ? Attendance::DailyState.user_name(report.operator_user, fallback: "辅导老师") : nil,
          responsible_tutors: tutors,
          responsible_tutor_names_label: tutor_names_label(tutors),
          can_proxy_send: student.in_care_on?(today: @today)
        }
      end
    end

    def build_unread_list(entries, tutors_by_group:)
      unread = entries.select { |e| e[:report]&.sent? && !e[:report].parent_read? }
      unread.sort_by! do |entry|
        [ entry[:report].sent_at || Time.at(0), entry[:report].id ]
      end

      unread.map do |entry|
        student = entry[:student]
        report = entry[:report]
        tutors = tutors_by_group.fetch(student.care_group_id, [])
        bound_count = student.parent_student_bindings.size

        {
          daily_report_id: report.id,
          student_id: student.id,
          full_name: student.full_name,
          nickname: student.nickname,
          grade: student.grade,
          campus_id: student.campus_id,
          campus_name: student.campus.name,
          care_group_id: student.care_group_id,
          care_group_name: student.care_group.name,
          school_class_name: student.school_class.full_name,
          sent_at: report.sent_at&.iso8601,
          sent_at_label: Attendance::DailyState.format_time_label(report.sent_at),
          sent_by_name: Attendance::DailyState.user_name(report.sent_by_user, fallback: "辅导老师"),
          bound_parent_count: bound_count,
          has_bound_parents: bound_count > 0,
          responsible_tutors: tutors,
          responsible_tutor_names_label: tutor_names_label(tutors)
        }
      end
    end

    def arrived_entry?(entry)
      entry[:state].status == Attendance::DailyState::STATUS_ARRIVED ||
        entry[:state].status == Attendance::DailyState::STATUS_DEPARTED
    end

    def tutor_names_label(tutors)
      return "暂未指派老师" if tutors.empty?

      tutors.map { |t| t[:display_name] }.join("、")
    end

    def percent(numerator, denominator)
      return 0 if denominator <= 0

      ((numerator * 100.0) / denominator).round
    end
  end
end
