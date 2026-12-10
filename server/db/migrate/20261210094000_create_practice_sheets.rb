class CreatePracticeSheets < ActiveRecord::Migration[8.1]
  def change
    create_table :practice_sheets do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :created_by_user, null: false, foreign_key: { to_table: :users }
      t.string :title, limit: 120, null: false
      t.date :practice_date, null: false
      t.integer :question_count, null: false, default: 6
      t.string :status, limit: 24, null: false, default: "queued"
      t.jsonb :source_mistake_ids, null: false, default: []
      t.jsonb :questions, null: false, default: []
      t.references :pdf_media_asset, null: true, foreign_key: { to_table: :media_assets, on_delete: :nullify }
      t.string :error_code, limit: 40
      t.string :error_message, limit: 200
      t.datetime :completed_at
      t.datetime :mastered_at
      t.references :mastered_by_user, null: true, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :practice_sheets, [ :student_id, :created_at ], name: "idx_practice_sheets_student_created"
    add_index :practice_sheets, [ :campus_id, :status ], name: "idx_practice_sheets_campus_status"
  end
end
