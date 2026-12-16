module Mistakes
  # Daily Solid Queue job scanning active spaced-review schedules for in-care students
  # and logging deterministic campus/student due & overdue aggregation metrics.
  class ReviewQueueSweepJob < ApplicationJob
    queue_as :default

    def perform(today: nil)
      target_date =
        if today.is_a?(Date)
          today
        elsif today.present?
          Input::IsoDate.parse!(today.to_s, default: Date.current)
        else
          Date.current
        end

      Mistakes::ReviewQueueService.daily_sweep!(today: target_date)
    end
  end
end
