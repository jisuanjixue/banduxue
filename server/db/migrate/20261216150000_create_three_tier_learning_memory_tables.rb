class CreateThreeTierLearningMemoryTables < ActiveRecord::Migration[8.1]
  def change
    # L2 knowledge mastery projection aggregated per (student_id, subject, knowledge_code).
    create_table :student_knowledge_snapshots do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.string :subject, null: false, limit: 16
      t.string :knowledge_code, null: false, limit: 80
      t.string :knowledge_label, null: false, limit: 64
      t.integer :total_mistakes_count, null: false, default: 0
      t.integer :review_pass_count, null: false, default: 0
      t.integer :review_fail_count, null: false, default: 0
      t.decimal :mastery_score, precision: 5, scale: 2, null: false, default: 0.0
      t.jsonb :evidence_event_ids, null: false, default: []
      t.jsonb :evidence_mistake_ids, null: false, default: []
      t.datetime :last_evaluated_at, null: false
      t.timestamps
    end

    add_index :student_knowledge_snapshots, [ :student_id, :subject, :knowledge_code ],
      unique: true,
      name: "idx_student_knowledge_snapshots_unique"
    add_index :student_knowledge_snapshots, [ :campus_id, :student_id ],
      name: "idx_student_knowledge_snapshots_campus_student"
    add_index :student_knowledge_snapshots, [ :student_id, :mastery_score ],
      name: "idx_student_knowledge_snapshots_student_mastery"

    # L3 dual-zone isolated Student Tutoring Profile:
    # - Manual Zone (`manual_*`): human staff only with optimistic lock & immutable revisions
    # - AI Zone (`ai_*`): weekly/async AI synthesizer only, strictly forbidden from mutating `manual_*`
    create_table :student_tutoring_profiles do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true, index: { unique: true }
      t.text :manual_notes, null: false, default: ""
      t.integer :manual_lock_version, null: false, default: 0
      t.references :manual_updated_by_user, null: true, foreign_key: { to_table: :users }
      t.datetime :manual_updated_at
      t.jsonb :ai_summary, null: false, default: {}
      t.jsonb :ai_evidence_refs, null: false, default: []
      t.integer :ai_version, null: false, default: 0
      t.datetime :ai_refreshed_at
      t.datetime :frozen_at
      t.timestamps
    end

    add_index :student_tutoring_profiles, [ :campus_id, :student_id ],
      name: "idx_student_tutoring_profiles_campus_student"

    # Strictly append-only immutable audit log for every manual notes edit.
    create_table :student_tutoring_profile_revisions do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :student_tutoring_profile, null: false, foreign_key: true
      t.references :editor_user, null: false, foreign_key: { to_table: :users }
      t.integer :lock_version_before, null: false
      t.integer :lock_version_after, null: false
      t.text :previous_notes, null: false, default: ""
      t.text :new_notes, null: false, default: ""
      t.string :change_reason, limit: 120
      t.datetime :recorded_at, null: false
      t.timestamps
    end

    add_index :student_tutoring_profile_revisions, [ :student_tutoring_profile_id, :recorded_at ],
      name: "idx_profile_revisions_profile_recorded"
    add_index :student_tutoring_profile_revisions, [ :student_id, :recorded_at ],
      name: "idx_profile_revisions_student_recorded"

    # Strictly append-only immutable L1 teacher correction facts for AI observations.
    create_table :student_profile_feedbacks do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :student_tutoring_profile, null: false, foreign_key: true
      t.references :submitted_by_user, null: false, foreign_key: { to_table: :users }
      t.string :insight_key, null: false, limit: 80
      t.string :insight_snapshot, null: false, default: "", limit: 300
      t.string :feedback_type, null: false, default: "inaccurate", limit: 32
      t.text :correction_note, null: false
      t.integer :ai_version_at_feedback, null: false, default: 0
      t.datetime :recorded_at, null: false
      t.timestamps
    end

    add_index :student_profile_feedbacks, [ :student_id, :recorded_at ],
      name: "idx_profile_feedbacks_student_recorded"
    add_index :student_profile_feedbacks, [ :student_tutoring_profile_id, :insight_key ],
      name: "idx_profile_feedbacks_profile_insight"
  end
end
