class CreateParentBindingsAndInvitations < ActiveRecord::Migration[8.1]
  def change
    create_table :parent_student_bindings do |t|
      t.references :student, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :relation_label, null: false
      t.boolean :is_primary, null: false, default: false
      t.references :invited_by_user, null: true, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :parent_student_bindings, [ :student_id, :user_id ], unique: true
    add_index :parent_student_bindings,
      :student_id,
      unique: true,
      where: "is_primary = true",
      name: "index_parent_bindings_single_primary_per_student"

    create_table :parent_binding_invitations do |t|
      t.references :student, null: false, foreign_key: true
      t.references :issued_by_user, null: false, foreign_key: { to_table: :users }
      t.string :invitation_type, null: false
      t.string :token, null: false
      t.datetime :expires_at, null: false
      t.integer :max_uses, null: false, default: 1
      t.integer :used_count, null: false, default: 0
      t.datetime :used_at
      t.datetime :revoked_at

      t.timestamps
    end

    add_index :parent_binding_invitations, :token, unique: true
  end
end
