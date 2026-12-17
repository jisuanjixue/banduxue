class CreateManagerCampusAssignments < ActiveRecord::Migration[8.1]
  def change
    create_table :manager_campus_assignments do |t|
      t.references :user, null: false, foreign_key: true
      t.references :campus, null: false, foreign_key: true
      t.boolean :active, null: false, default: true
      t.timestamps
    end

    add_index :manager_campus_assignments, [ :user_id, :campus_id ], unique: true
    add_index :manager_campus_assignments, [ :user_id, :active ], name: "idx_manager_campus_assignments_user_active"
  end
end
