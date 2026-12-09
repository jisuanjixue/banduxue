module DailyReports
  # Thin Solid Queue adapter delegating grade-band AI draft execution into DailyReports::Publishing.
  class GenerateDraftJob < ApplicationJob
    queue_as :default

    def perform(daily_report_id:)
      DailyReports::Publishing.execute_ai_draft!(daily_report_id: daily_report_id)
    end
  end
end
