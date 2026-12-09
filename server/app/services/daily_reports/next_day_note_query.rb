module DailyReports
  # Batch query locating each student's most recent prior sent DailyReport strictly before
  # target_date (automatically bridging weekends and leave days to the next care day).
  # Returns a pinned Next-Day Note only when that latest prior report contains a non-blank note.
  class NextDayNoteQuery
    def self.for_students(student_ids:, target_date:)
      ids = Array(student_ids).compact.uniq
      return {} if ids.empty?

      latest_prior_reports = DailyReport.sent
        .includes(:next_day_note_acknowledged_by_user)
        .select("DISTINCT ON (student_id) daily_reports.*")
        .where(student_id: ids)
        .where("report_date < ?", target_date)
        .order(Arel.sql("student_id ASC, report_date DESC, id DESC"))
        .to_a

      latest_prior_reports.each_with_object({}) do |report, map|
        next if report.next_day_note.blank?

        map[report.student_id] = DailyReports::Serializers.pinned_next_day_note(report)
      end
    end

    def self.for_student(student_id:, target_date:)
      for_students(student_ids: [ student_id ], target_date: target_date)[student_id]
    end
  end
end
