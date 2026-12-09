class CreateLeaveRequestsAndAttendanceRecords < ActiveRecord::Migration[8.1]
  def change
    create_table :leave_requests do |t|
      t.references :student, null: false, foreign_key: true
      t.references :requested_by_user, null: false, foreign_key: { to_table: :users }
      t.references :cancelled_by_user, foreign_key: { to_table: :users }
      t.date :attendance_date, null: false
      t.string :reason, null: false, limit: 200
      t.string :status, null: false, default: "active", limit: 20
      t.datetime :cancelled_at

      t.timestamps
    end

    add_index :leave_requests, [ :student_id, :attendance_date, :status ],
      name: "index_leave_requests_on_student_date_status"
    add_index :leave_requests, [ :student_id, :attendance_date ],
      unique: true,
      where: "status = 'active'",
      name: "index_leave_requests_unique_active_per_student_date"

    create_table :attendance_records do |t|
      t.references :student, null: false, foreign_key: true
      t.references :campus, null: false, foreign_key: { to_table: :campuses }
      t.references :care_group, null: false, foreign_key: true
      t.date :attendance_date, null: false
      t.string :status, null: false, default: "pending", limit: 20

      t.datetime :arrived_at
      t.references :arrived_by_user, foreign_key: { to_table: :users }
      t.boolean :arrived_is_cross_group, null: false, default: false

      t.datetime :departed_at
      t.references :departed_by_user, foreign_key: { to_table: :users }
      t.boolean :departed_is_cross_group, null: false, default: false

      t.references :operator_user, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :attendance_records, [ :student_id, :attendance_date ],
      unique: true,
      name: "index_attendance_records_unique_student_date"
    add_index :attendance_records, [ :campus_id, :care_group_id, :attendance_date ],
      name: "index_attendance_records_on_campus_group_date"
  end
end
