class CreateStudentHomeworkTasks < ActiveRecord::Migration[8.1]
  def change
    create_table :student_homework_tasks do |t|
      t.references :campus, null: false, foreign_key: true
      t.references :student, null: false, foreign_key: true
      t.date :homework_date, null: false
      t.references :homework_item, null: true, foreign_key: true
      t.string :task_kind, null: false, default: "shared", limit: 20
      t.string :subject, null: false, limit: 30
      t.string :title, null: false, limit: 200
      t.integer :estimated_minutes, null: false, default: 20
      t.string :status, null: false, default: "not_started", limit: 20
      t.boolean :exempt, null: false, default: false
      t.integer :duration_minutes, null: false, default: 0
      t.datetime :timer_started_at, null: true
      t.integer :position, null: false, default: 0
      t.references :created_by_user, null: false, foreign_key: { to_table: :users }
      t.references :updated_by_user, null: false, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :student_homework_tasks,
      [ :student_id, :homework_date, :homework_item_id ],
      unique: true,
      where: "homework_item_id IS NOT NULL",
      name: "idx_student_hw_tasks_unique_shared"
    add_index :student_homework_tasks,
      [ :student_id, :homework_date ],
      name: "idx_student_hw_tasks_student_date"
    add_index :student_homework_tasks,
      [ :campus_id, :homework_date ],
      name: "idx_student_hw_tasks_campus_date"
  end
end
