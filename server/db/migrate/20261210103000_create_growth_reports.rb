class CreateGrowthReports < ActiveRecord::Migration[8.1]
  def change
    create_table :growth_reports do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.string :period_type, limit: 20, null: false
      t.date :period_start_on, null: false
      t.date :period_end_on, null: false
      t.string :status, limit: 30, null: false, default: "ai_generating"
      t.string :title, limit: 120, null: false
      t.jsonb :stats_snapshot, null: false, default: {}
      t.references :early_handwriting_photo, null: true, foreign_key: { to_table: :daily_report_photos, on_delete: :nullify }
      t.references :early_handwriting_media_asset, null: true, foreign_key: { to_table: :media_assets, on_delete: :nullify }
      t.date :early_handwriting_date
      t.references :latest_handwriting_photo, null: true, foreign_key: { to_table: :daily_report_photos, on_delete: :nullify }
      t.references :latest_handwriting_media_asset, null: true, foreign_key: { to_table: :media_assets, on_delete: :nullify }
      t.date :latest_handwriting_date
      t.text :ai_summary
      t.text :ai_advice
      t.string :ai_fallback_reason, limit: 30
      t.string :ai_fallback_message, limit: 200
      t.boolean :used_standard_template, null: false, default: false
      t.references :operator_user, null: true, foreign_key: { to_table: :users }
      t.references :sent_by_user, null: true, foreign_key: { to_table: :users }
      t.datetime :sent_at

      t.timestamps
    end

    add_index :growth_reports, [ :student_id, :period_type, :period_start_on, :period_end_on ],
              unique: true,
              name: "idx_growth_reports_unique_student_period"
    add_index :growth_reports, [ :campus_id, :period_type, :status ],
              name: "idx_growth_reports_campus_period_status"
    add_index :growth_reports, [ :student_id, :status, :period_end_on ],
              name: "idx_growth_reports_student_status_end"
  end
end
