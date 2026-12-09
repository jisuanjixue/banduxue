class CreateStudents < ActiveRecord::Migration[8.1]
  def change
    create_table :students do |t|
      t.references :campus, null: false, foreign_key: { to_table: :campuses }
      t.references :school_class, null: false, foreign_key: true
      t.references :care_group, null: false, foreign_key: true
      t.string :full_name, null: false
      t.string :nickname, null: false
      t.integer :grade, null: false
      t.date :care_expires_on, null: false
      t.string :lifecycle_status, null: false, default: "in_care"
      t.datetime :archived_at
      t.integer :habit_points_balance, null: false, default: 0

      t.timestamps
    end

    add_index :students, [ :campus_id, :lifecycle_status ]
    add_index :students, [ :care_group_id, :lifecycle_status ]
    add_index :students, :care_expires_on
  end
end
