module Memory
  # Weekly Solid Queue recurring job refreshing L3 AI Tutoring Profiles right before
  # weekly GrowthReport draft generation. Automatically skips expired and archived students.
  class WeeklyProfileRefreshJob < ApplicationJob
    queue_as :default

    def perform(reference_date: nil)
      ref_date =
        if reference_date.is_a?(Date)
          reference_date
        elsif reference_date.present?
          Input::IsoDate.parse!(reference_date.to_s, default: Date.current)
        else
          Date.current
        end

      Memory::ProfileSynthesizer.batch_refresh_weekly!(reference_date: ref_date)
    end
  end
end
