class AddPublishedFieldsToPracticeSheets < ActiveRecord::Migration[8.1]
  def change
    add_column :practice_sheets, :published_at, :datetime
    add_reference :practice_sheets, :published_by_user, foreign_key: { to_table: :users }
  end
end
