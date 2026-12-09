class CreateDailyReportsAndPhotos < ActiveRecord::Migration[8.1]
  def change
    create_table :daily_reports do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :care_group, null: false, foreign_key: true
      t.date :report_date, null: false
      t.string :grade_band, null: false, limit: 20
      t.string :status, null: false, default: "collecting", limit: 30
      t.references :voice_media_asset, null: true, foreign_key: { to_table: :media_assets }
      t.text :voice_transcript
      t.text :tutor_notes
      t.text :ai_highlight
      t.text :ai_detail
      t.text :ai_advice
      t.string :ai_fallback_reason, limit: 30
      t.string :ai_fallback_message, limit: 200
      t.boolean :used_standard_template, null: false, default: false
      t.jsonb :homework_summary_snapshot, null: false, default: {}
      t.references :operator_user, null: false, foreign_key: { to_table: :users }
      t.references :sent_by_user, null: true, foreign_key: { to_table: :users }
      t.datetime :sent_at

      t.timestamps
    end

    add_index :daily_reports,
      [ :student_id, :report_date ],
      unique: true,
      name: "idx_daily_reports_student_date"
    add_index :daily_reports,
      [ :campus_id, :report_date, :status ],
      name: "idx_daily_reports_campus_date_status"

    create_table :daily_report_photos do |t|
      t.references :daily_report, null: false, foreign_key: true
      t.references :media_asset, null: false, foreign_key: true
      t.boolean :is_handwriting_sample, null: false, default: false
      t.boolean :contains_mistake, null: false, default: false
      t.integer :position, null: false, default: 0

      t.timestamps
    end

    add_index :daily_report_photos,
      [ :daily_report_id, :media_asset_id ],
      unique: true,
      name: "idx_daily_report_photos_unique"
    add_index :daily_report_photos,
      [ :daily_report_id, :position, :id ],
      name: "idx_daily_report_photos_order"
  end
end
