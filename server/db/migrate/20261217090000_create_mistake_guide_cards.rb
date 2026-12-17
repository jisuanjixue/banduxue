class CreateMistakeGuideCards < ActiveRecord::Migration[8.1]
  def change
    create_table :mistake_guide_cards do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :mistake_record, null: false, foreign_key: true, index: { unique: true }
      t.string :status, null: false, default: "queued", limit: 24
      t.string :prompt_version, null: false, default: "v1", limit: 24
      t.string :content_hash, limit: 64
      t.boolean :cache_hit, null: false, default: false
      t.string :fallback_reason, limit: 64
      t.string :trigger_source, null: false, default: "manual", limit: 32
      t.text :step1_focus, null: false, default: ""
      t.text :step2_hint, null: false, default: ""
      t.text :step3_mini_check, null: false, default: ""
      t.text :folded_answer, null: false, default: ""
      t.boolean :answer_default_folded, null: false, default: true
      t.integer :generation_duration_ms
      t.references :created_by_user, null: true, foreign_key: { to_table: :users }
      t.references :updated_by_user, null: true, foreign_key: { to_table: :users }
      t.references :approved_by_user, null: true, foreign_key: { to_table: :users }
      t.datetime :approved_at
      t.string :published_via, limit: 32
      t.datetime :generated_at
      t.timestamps
    end

    add_index :mistake_guide_cards, [ :content_hash, :prompt_version, :status ],
      name: "idx_mistake_guide_cards_cache_lookup"
    add_index :mistake_guide_cards, [ :campus_id, :student_id, :status ],
      name: "idx_mistake_guide_cards_campus_student_status"
    add_index :mistake_guide_cards, [ :student_id, :status ],
      name: "idx_mistake_guide_cards_student_status"
  end
end
