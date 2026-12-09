class CreateSchoolHomeworkListsAndItems < ActiveRecord::Migration[8.1]
  def change
    create_table :school_homework_lists do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :school_class, null: false, foreign_key: true
      t.date :homework_date, null: false
      t.references :source_media_asset, null: true, foreign_key: { to_table: :media_assets }
      t.references :created_by_user, null: false, foreign_key: { to_table: :users }
      t.references :updated_by_user, null: false, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :school_homework_lists,
      [ :school_class_id, :homework_date ],
      unique: true,
      name: "idx_school_homework_lists_class_date"
    add_index :school_homework_lists,
      [ :campus_id, :homework_date ],
      name: "idx_school_homework_lists_campus_date"

    create_table :homework_items do |t|
      t.references :school_homework_list, null: false, foreign_key: true
      t.string :subject, null: false, limit: 30
      t.string :title, null: false, limit: 200
      t.integer :estimated_minutes, null: false, default: 20
      t.integer :position, null: false, default: 0
      t.string :source, null: false, default: "manual"
      t.references :created_by_user, null: false, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :homework_items,
      [ :school_homework_list_id, :position, :id ],
      name: "idx_homework_items_list_order"
  end
end
