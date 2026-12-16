module Mistakes
  # Daily Solid Queue job scanning active spaced-review schedules for in-care students
  # and logging deterministic campus/student due & overdue aggregation metrics.
  class ReviewQueueSweepJob < ApplicationJob
    queue_as :default

    def perform(today: nil)
      target_date = Input::IsoDate.parse!(today, default: Date.current)

      Mistakes::ReviewQueueService.daily_sweep!(today: target_date)
    end
  end
end
