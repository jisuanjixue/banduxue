module Acquisition
  # Solid Queue worker executing prospective-parent AI mistake diagnosis via Ai::AsyncTaskRunner.
  class GuestDiagnosisJob < ApplicationJob
    queue_as :default

    def perform(guest_diagnosis_id:)
      Acquisition::GuestDiagnosisService.execute_ai_diagnosis!(guest_diagnosis_id: guest_diagnosis_id)
    end
  end
end
