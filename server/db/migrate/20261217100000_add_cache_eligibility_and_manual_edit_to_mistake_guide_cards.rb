class AddCacheEligibilityAndManualEditToMistakeGuideCards < ActiveRecord::Migration[8.1]
  def change
    add_column :mistake_guide_cards, :manually_edited, :boolean, null: false, default: false
    add_column :mistake_guide_cards, :cache_eligible, :boolean, null: false, default: false

    add_index :mistake_guide_cards,
      [ :content_hash, :prompt_version, :cache_eligible ],
      name: "idx_mistake_guide_cards_cache_eligible_lookup"
  end
end
