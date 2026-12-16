class AddReviewQueueFieldsToMistakeRecords < ActiveRecord::Migration[8.1]
  def change
    # Shared V2.5 spaced-review columns on MistakeRecord (3 / 7 / 21-day Review Queue).
    # Storing the active schedule directly on MistakeRecord guarantees at most one active
    # review schedule per mistake record at any point in time.
    add_column :mistake_records, :review_stage, :integer, default: 0, null: false
    add_column :mistake_records, :next_review_on, :date
    add_column :mistake_records, :last_reviewed_at, :datetime
    add_column :mistake_records, :review_retry_count, :integer, default: 0, null: false
    add_column :mistake_records, :mastery_evidence_count, :integer, default: 0, null: false

    add_index :mistake_records, :next_review_on, name: "idx_mistake_records_next_review_on"
    add_index :mistake_records, [ :campus_id, :review_stage, :next_review_on ],
      name: "idx_mistake_records_campus_stage_next_review"
    add_index :mistake_records, [ :student_id, :review_stage, :next_review_on ],
      name: "idx_mistake_records_student_stage_next_review"
  end
end
