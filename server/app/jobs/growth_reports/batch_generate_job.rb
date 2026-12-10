module GrowthReports
  # Thin recurring Solid Queue job generating weekly/monthly GrowthReport drafts for all in_care students.
  class BatchGenerateJob < ApplicationJob
    queue_as :default

    def perform(period_type: GrowthReport::PERIOD_WEEKLY, reference_date: nil)
      ref_date =
        if reference_date.present?
          Input::IsoDate.parse!(reference_date, default: Date.current)
        else
          Date.current
        end

      # For monthly cron running on days 28-31, only fire on the actual last day of the month unless overridden.
      if period_type.to_s == GrowthReport::PERIOD_MONTHLY && reference_date.nil? && ref_date != ref_date.end_of_month
        return
      end

      GrowthReports::Publishing.batch_generate_scheduled!(
        period_type: period_type,
        reference_date: ref_date
      )
    end
  end
end
