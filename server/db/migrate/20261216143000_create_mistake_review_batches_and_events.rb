class CreateMistakeReviewBatchesAndEvents < ActiveRecord::Migration[8.1]
  def change
    # Shared V2.5 L1 batch settlement audit table (append-only once settled).
    # Enforces per-student idempotency via unique (student_id, idempotency_key) index.
    create_table :mistake_review_batches do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :practice_sheet, null: true, foreign_key: true
      t.references :operator_user, null: false, foreign_key: { to_table: :users }
      t.string :idempotency_key, null: false, limit: 120
      t.integer :total_count, null: false, default: 0
      t.integer :passed_count, null: false, default: 0
      t.integer :failed_count, null: false, default: 0
      t.integer :mastered_count, null: false, default: 0
      t.jsonb :summary_payload, null: false, default: {}
      t.datetime :settled_at, null: false
      t.timestamps
    end

    add_index :mistake_review_batches, [ :student_id, :idempotency_key ],
      unique: true,
      name: "idx_mistake_review_batches_student_idempotency"
    add_index :mistake_review_batches, [ :practice_sheet_id, :settled_at ],
      name: "idx_mistake_review_batches_sheet_settled"
    add_index :mistake_review_batches, [ :campus_id, :settled_at ],
      name: "idx_mistake_review_batches_campus_settled"

    # Shared V2.5 L1 raw fact ledger (append-only immutable spaced-review events).
    create_table :mistake_review_events do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :mistake_record, null: false, foreign_key: true
      t.references :mistake_review_batch, null: true, foreign_key: true
      t.references :practice_sheet, null: true, foreign_key: true
      t.references :operator_user, null: false, foreign_key: { to_table: :users }
      t.integer :stage_before, null: false
      t.integer :stage_after, null: false
      t.string :status_before, null: false, limit: 32
      t.string :status_after, null: false, limit: 32
      t.string :outcome, null: false, limit: 16
      t.string :source, null: false, limit: 32
      t.datetime :recorded_at, null: false
      t.timestamps
    end

    add_index :mistake_review_events, [ :student_id, :recorded_at ],
      name: "idx_mistake_review_events_student_recorded"
    add_index :mistake_review_events, [ :mistake_record_id, :recorded_at ],
      name: "idx_mistake_review_events_mistake_recorded"
    add_index :mistake_review_events, [ :campus_id, :recorded_at ],
      name: "idx_mistake_review_events_campus_recorded"
  end
end
