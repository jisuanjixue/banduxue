class CreateTutorAssignments < ActiveRecord::Migration[8.1]
  def change
    create_table :tutor_assignments do |t|
      t.references :user, null: false, foreign_key: true
      t.references :campus, null: false, foreign_key: { to_table: :campuses }
      t.references :care_group, null: true, foreign_key: true
      t.string :tutor_name, null: false
      t.string :phone_number, null: false
      t.boolean :active, null: false, default: true

      t.timestamps
    end
    add_index :tutor_assignments, [ :campus_id, :phone_number ], unique: true
    add_index :tutor_assignments, :phone_number
  end
end
