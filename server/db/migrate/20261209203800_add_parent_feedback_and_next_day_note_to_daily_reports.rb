class AddParentFeedbackAndNextDayNoteToDailyReports < ActiveRecord::Migration[8.1]
  def change
    change_table :daily_reports, bulk: true do |t|
      t.datetime :first_read_at
      t.references :first_read_by_user, null: true, foreign_key: { to_table: :users }
      t.string :first_read_by_label, limit: 40

      t.string :parent_reaction, limit: 60
      t.datetime :parent_reacted_at
      t.references :parent_reacted_by_user, null: true, foreign_key: { to_table: :users }
      t.string :parent_reacted_by_label, limit: 40

      t.string :next_day_note, limit: 200
      t.datetime :next_day_note_submitted_at
      t.references :next_day_note_by_user, null: true, foreign_key: { to_table: :users }
      t.string :next_day_note_by_label, limit: 40
      t.datetime :next_day_note_acknowledged_at
      t.references :next_day_note_acknowledged_by_user, null: true, foreign_key: { to_table: :users }
    end

    add_index :daily_reports,
      [ :student_id, :report_date ],
      where: "status = 'sent' AND next_day_note IS NOT NULL AND next_day_note <> ''",
      name: "idx_daily_reports_pinned_notes"
  end
end
