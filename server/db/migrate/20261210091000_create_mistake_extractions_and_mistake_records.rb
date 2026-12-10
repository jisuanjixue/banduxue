class CreateMistakeExtractionsAndMistakeRecords < ActiveRecord::Migration[8.1]
  def change
    create_table :mistake_extractions do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :media_asset, null: false, foreign_key: true
      t.references :daily_report, null: true, foreign_key: { on_delete: :nullify }
      t.references :daily_report_photo, null: true, foreign_key: { on_delete: :nullify }
      t.date :recorded_date, null: false
      t.string :status, limit: 24, null: false, default: "queued"
      t.integer :extracted_count, null: false, default: 0
      t.string :error_code, limit: 40
      t.string :error_message, limit: 200
      t.references :requested_by_user, null: false, foreign_key: { to_table: :users }
      t.datetime :completed_at

      t.timestamps
    end

    add_index :mistake_extractions, [ :student_id, :created_at ], name: "idx_mistake_extractions_student_created"
    add_index :mistake_extractions, :daily_report_photo_id,
              unique: true,
              where: "daily_report_photo_id IS NOT NULL",
              name: "idx_mistake_extractions_unique_dr_photo"
    add_index :mistake_extractions, [ :campus_id, :status ], name: "idx_mistake_extractions_campus_status"

    create_table :mistake_records do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :daily_report, null: true, foreign_key: { on_delete: :nullify }
      t.references :daily_report_photo, null: true, foreign_key: { on_delete: :nullify }
      t.references :mistake_extraction, null: true, foreign_key: { on_delete: :nullify }
      t.references :source_media_asset, null: true, foreign_key: { to_table: :media_assets, on_delete: :nullify }
      t.date :recorded_date, null: false
      t.integer :grade, null: false
      t.string :subject, limit: 20, null: false
      t.text :question_summary, null: false
      t.jsonb :knowledge_tags, null: false, default: []
      t.text :cause_diagnosis, null: false
      t.string :status, limit: 30, null: false, default: "pending_correction"
      t.datetime :status_updated_at, null: false
      t.references :status_updated_by_user, null: false, foreign_key: { to_table: :users }
      t.string :source, limit: 20, null: false, default: "ai_vision"
      t.references :created_by_user, null: false, foreign_key: { to_table: :users }
      t.references :updated_by_user, null: false, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :mistake_records, [ :student_id, :recorded_date, :id ], name: "idx_mistake_records_student_date"
    add_index :mistake_records, [ :student_id, :subject, :status ], name: "idx_mistake_records_student_sub_status"
    add_index :mistake_records, [ :campus_id, :status ], name: "idx_mistake_records_campus_status"
    add_index :mistake_records, :knowledge_tags, using: :gin, name: "idx_mistake_records_knowledge_tags"
  end
end
