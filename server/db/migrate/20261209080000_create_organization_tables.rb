class CreateOrganizationTables < ActiveRecord::Migration[8.1]
  def change
    create_table :campuses do |t|
      t.string :name, null: false
      t.string :address, null: false, default: ""
      t.string :contact_phone, null: false, default: ""
      t.string :status, null: false, default: "open"

      t.timestamps
    end

    create_table :school_classes do |t|
      t.references :campus, null: false, foreign_key: { to_table: :campuses }
      t.string :school_name, null: false
      t.integer :grade, null: false
      t.integer :class_number, null: false

      t.timestamps
    end
    add_index :school_classes,
      [ :campus_id, :school_name, :grade, :class_number ],
      unique: true,
      name: "index_school_classes_uniqueness"

    create_table :care_groups do |t|
      t.references :campus, null: false, foreign_key: { to_table: :campuses }
      t.string :name, null: false
      t.string :grade_band_description, null: false, default: ""
      t.references :lead_tutor_user, null: true, foreign_key: { to_table: :users }

      t.timestamps
    end
    add_index :care_groups, [ :campus_id, :name ], unique: true
  end
end
