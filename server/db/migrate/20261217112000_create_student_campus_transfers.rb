class CreateStudentCampusTransfers < ActiveRecord::Migration[8.1]
  def change
    create_table :student_campus_transfers do |t|
      t.references :student, null: false, foreign_key: true
      t.references :from_campus, null: false, foreign_key: { to_table: :campuses }
      t.references :to_campus, null: false, foreign_key: { to_table: :campuses }
      t.references :from_school_class, null: false, foreign_key: { to_table: :school_classes }
      t.references :to_school_class, null: false, foreign_key: { to_table: :school_classes }
      t.references :from_care_group, null: false, foreign_key: { to_table: :care_groups }
      t.references :to_care_group, null: false, foreign_key: { to_table: :care_groups }
      t.references :transferred_by_user, null: false, foreign_key: { to_table: :users }
      t.string :reason, null: false, default: "", limit: 200
      t.jsonb :migrated_counts, null: false, default: {}
      t.datetime :transferred_at, null: false
      t.timestamps
    end

    add_index :student_campus_transfers, [ :student_id, :transferred_at ], name: "idx_student_campus_transfers_student_time"
  end
end
