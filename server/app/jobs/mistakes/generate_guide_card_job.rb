module Mistakes
  # Thin Solid Queue adapter delegating async Spoiler-Free Socratic Guide Card generation,
  # same-brand content-hash cache reuse, and 15s fallback persistence to Mistakes::SocraticGuideService.
  class GenerateGuideCardJob < ApplicationJob
    queue_as :default

    def perform(guide_card_id:, bypass_cache: false)
      Mistakes::SocraticGuideService.execute!(
        guide_card_id: guide_card_id,
        bypass_cache: bypass_cache
      )
    end
  end
end
