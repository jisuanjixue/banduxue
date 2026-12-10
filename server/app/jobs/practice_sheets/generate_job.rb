module PracticeSheets
  # Thin Solid Queue adapter delegating async variant generation & A4 PDF rendering to PracticeSheets::Generator.
  class GenerateJob < ApplicationJob
    queue_as :default

    def perform(practice_sheet_id:)
      PracticeSheets::Generator.execute!(practice_sheet_id: practice_sheet_id)
    end
  end
end
