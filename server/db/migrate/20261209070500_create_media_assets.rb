class CreateMediaAssets < ActiveRecord::Migration[8.1]
  def change
    create_table :media_assets do |t|
      t.references :uploaded_by, null: false, foreign_key: { to_table: :users }
      t.references :owner_user, null: false, foreign_key: { to_table: :users }
      t.string :category, null: false, default: "general"
      t.string :moderation_status, null: false, default: "approved"

      t.timestamps
    end
  end
end
