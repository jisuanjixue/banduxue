class CreateHabitPointsAndHonorBadges < ActiveRecord::Migration[8.1]
  def change
    add_column :students, :habit_points_total_earned, :integer, null: false, default: 0
    add_column :daily_reports, :selected_habit_rule_ids, :jsonb, null: false, default: []

    create_table :habit_point_rules do |t|
      t.references :campus, null: false, foreign_key: true
      t.string :label, limit: 40, null: false
      t.integer :points, null: false
      t.boolean :active, null: false, default: true
      t.integer :position, null: false, default: 0

      t.timestamps
    end

    add_index :habit_point_rules, [ :campus_id, :label ], unique: true, name: "idx_habit_point_rules_campus_label"
    add_index :habit_point_rules, [ :campus_id, :active, :position, :id ], name: "idx_habit_point_rules_campus_order"

    create_table :honor_badges do |t|
      t.references :campus, null: false, foreign_key: true
      t.string :name, limit: 40, null: false
      t.string :icon_key, limit: 30, null: false, default: "award"
      t.integer :required_total_points, null: false
      t.string :description, limit: 120, null: false, default: ""
      t.boolean :active, null: false, default: true
      t.integer :position, null: false, default: 0

      t.timestamps
    end

    add_index :honor_badges, [ :campus_id, :name ], unique: true, name: "idx_honor_badges_campus_name"
    add_index :honor_badges, [ :campus_id, :active, :required_total_points, :id ], name: "idx_honor_badges_campus_threshold"

    create_table :habit_point_ledgers do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :daily_report, null: true, foreign_key: { on_delete: :nullify }
      t.string :entry_type, limit: 30, null: false
      t.integer :points_delta, null: false
      t.integer :balance_after, null: false
      t.string :title, limit: 140, null: false
      t.jsonb :awarded_rules_snapshot, null: false, default: []
      t.string :reward_name, limit: 80
      t.references :operator_user, null: false, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :habit_point_ledgers, [ :student_id, :created_at, :id ], name: "idx_habit_point_ledgers_student_time"
    add_index :habit_point_ledgers, :daily_report_id,
              unique: true,
              where: "daily_report_id IS NOT NULL AND entry_type = 'daily_report_award'",
              name: "idx_habit_point_ledgers_unique_daily_report"
    add_index :habit_point_ledgers, [ :campus_id, :entry_type ], name: "idx_habit_point_ledgers_campus_type"

    create_table :student_badges do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.references :honor_badge, null: true, foreign_key: { on_delete: :nullify }
      t.string :badge_name_snapshot, limit: 40, null: false
      t.string :badge_icon_key_snapshot, limit: 30, null: false, default: "award"
      t.integer :required_total_points_snapshot, null: false
      t.integer :earned_total_points_at_unlock, null: false
      t.date :unlocked_on, null: false
      t.datetime :unlocked_at, null: false
      t.references :source_ledger, null: true, foreign_key: { to_table: :habit_point_ledgers, on_delete: :nullify }

      t.timestamps
    end

    add_index :student_badges, [ :student_id, :honor_badge_id ],
              unique: true,
              where: "honor_badge_id IS NOT NULL",
              name: "idx_student_badges_unique_student_badge"
    add_index :student_badges, [ :student_id, :unlocked_on, :id ], name: "idx_student_badges_student_date"
  end
end
