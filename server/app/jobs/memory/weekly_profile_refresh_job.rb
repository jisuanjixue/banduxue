module Memory
  # Weekly Solid Queue recurring job refreshing L3 AI Tutoring Profiles right before
  # weekly GrowthReport draft generation. Automatically skips expired and archived students.
  class WeeklyProfileRefreshJob < ApplicationJob
    queue_as :default

    def perform(reference_date: nil)
      ref_date = Input::IsoDate.parse!(reference_date, default: Date.current)

      Memory::ProfileSynthesizer.batch_refresh_weekly!(reference_date: ref_date)
    end
  end
end
