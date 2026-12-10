module Mistakes
  # Thin Solid Queue adapter delegating async vision mistake extraction to Mistakes::Extractor.
  class ExtractFromPhotoJob < ApplicationJob
    queue_as :default

    def perform(extraction_id:)
      Mistakes::Extractor.execute!(extraction_id: extraction_id)
    end
  end
end
