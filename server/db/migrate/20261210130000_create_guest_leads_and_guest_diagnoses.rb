class CreateGuestLeadsAndGuestDiagnoses < ActiveRecord::Migration[8.1]
  def change
    create_table :guest_leads do |t|
      t.string :phone_number, null: false
      t.references :user, foreign_key: true
      t.references :referrer_parent_user, foreign_key: { to_table: :users }
      t.references :referrer_student, foreign_key: { to_table: :students }
      t.references :referrer_campus, foreign_key: { to_table: :campuses }
      t.string :referrer_relation_label
      t.string :referral_code
      t.datetime :first_referred_at
      t.integer :diagnosis_used_count, null: false, default: 0
      t.integer :diagnosis_quota_limit, null: false, default: 2
      t.integer :latest_grade
      t.string :latest_subject
      t.string :latest_weak_points_summary
      t.datetime :last_diagnosed_at
      t.datetime :authorized_at, null: false

      t.timestamps
    end

    add_index :guest_leads, :phone_number, unique: true
    add_index :guest_leads, :last_diagnosed_at
    add_index :guest_leads, :authorized_at

    create_table :guest_diagnoses do |t|
      t.references :guest_lead, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :phone_number, null: false
      t.references :media_asset, null: false, foreign_key: true
      t.references :referrer_parent_user, foreign_key: { to_table: :users }
      t.references :referrer_student, foreign_key: { to_table: :students }
      t.references :referrer_campus, foreign_key: { to_table: :campuses }
      t.string :status, null: false, default: "queued"
      t.integer :child_grade
      t.string :subject
      t.jsonb :weak_knowledge_points, null: false, default: []
      t.text :mistake_summary
      t.text :cause_analysis
      t.text :home_guidance
      t.string :error_code
      t.string :error_message
      t.datetime :completed_at

      t.timestamps
    end

    add_index :guest_diagnoses, :phone_number
    add_index :guest_diagnoses, [ :guest_lead_id, :created_at ]
  end
end
