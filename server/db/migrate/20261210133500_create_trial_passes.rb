class CreateTrialPasses < ActiveRecord::Migration[8.1]
  def change
    create_table :trial_passes do |t|
      t.references :guest_lead, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :phone_number, null: false, limit: 20
      t.references :campus, null: false, foreign_key: true

      t.string :code, null: false, limit: 20
      t.string :child_nickname, null: false, limit: 20
      t.string :child_nickname_normalized, null: false, limit: 20
      t.string :school_name, null: false, limit: 40
      t.integer :grade, null: false
      t.date :planned_visit_date, null: false
      t.string :status, null: false, default: "issued", limit: 20

      # First-referrer attribution snapshot locked from GuestLead / valid referral link
      t.references :referrer_parent_user, null: true, foreign_key: { to_table: :users }
      t.references :referrer_student, null: true, foreign_key: { to_table: :students }
      t.references :referrer_campus, null: true, foreign_key: { to_table: :campuses }
      t.string :referrer_relation_label, limit: 20
      t.string :referral_code, limit: 32

      # In-store redemption tracking
      t.datetime :redeemed_at
      t.references :redeemed_by_user, null: true, foreign_key: { to_table: :users }

      # Conversion & referral reward ledger tracking
      t.datetime :converted_at
      t.references :converted_by_user, null: true, foreign_key: { to_table: :users }
      t.integer :reward_extend_days, null: false, default: 0
      t.integer :reward_habit_points, null: false, default: 0
      t.string :reward_note, limit: 160
      t.date :reward_student_expires_on_after
      t.references :reward_habit_point_ledger, null: true, foreign_key: { to_table: :habit_point_ledgers }

      t.timestamps
    end

    add_index :trial_passes, :code, unique: true
    add_index :trial_passes, [ :status, :planned_visit_date ]
    add_index :trial_passes, [ :referrer_parent_user_id, :referrer_student_id, :created_at ],
      name: "index_trial_passes_on_referrer_and_created_at"
    add_index :trial_passes, [ :phone_number, :child_nickname_normalized ],
      unique: true,
      where: "status = 'issued'",
      name: "index_trial_passes_unique_active_per_phone_and_child"
  end
end
