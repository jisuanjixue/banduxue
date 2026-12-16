module Memory
  # On-demand asynchronous Solid Queue job refreshing a single active student's L3 AI zone
  # (triggered by teacher L1 feedback submission or manual refresh request).
  class RefreshStudentProfileJob < ApplicationJob
    queue_as :default

    def perform(student_id:, reference_date: nil)
      ref_date =
        if reference_date.is_a?(Date)
          reference_date
        elsif reference_date.present?
          Input::IsoDate.parse!(reference_date.to_s, default: Date.current)
        else
          Date.current
        end

      Memory::ProfileSynthesizer.refresh_student!(student_id: student_id, reference_date: ref_date)
    end
  end
end
