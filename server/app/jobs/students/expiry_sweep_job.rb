module Students
  # Daily Solid Queue sweep transitioning overdue in_care students to expired
  # so they automatically leave daily attendance rosters while keeping historical parent read access.
  class ExpirySweepJob < ApplicationJob
    queue_as :default

    def perform(today: Date.current)
      Student.refresh_expired_statuses!(today: today)
    end
  end
end
