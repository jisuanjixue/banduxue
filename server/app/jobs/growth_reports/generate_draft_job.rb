module GrowthReports
  # Thin Solid Queue adapter delegating async GrowthReport AI summary generation to GrowthReports::Publishing.
  class GenerateDraftJob < ApplicationJob
    queue_as :default

    def perform(growth_report_id:)
      GrowthReports::Publishing.execute_ai_draft!(growth_report_id: growth_report_id)
    end
  end
end
