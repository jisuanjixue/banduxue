require "test_helper"

class StudentCustomTasksAndDurationTrackingTest < ActionDispatch::IntegrationTest
  test "tutor views synced class homework, adds/deletes custom task, and marks exempt without affecting classmates" do
    fixture = setup_homework_fixture
    today = Date.current.iso8601

    # 1) Opening in_care student's homework board shows all synced class items + live summary
    get "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework",
      params: { date: today },
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal true, json_body["synced_active"]
    assert_equal 2, json_body["items"].size
    assert_equal 2, json_body.dig("summary", "total_count")
    assert_equal 0, json_body.dig("summary", "completed_count")
    assert_equal 0, json_body.dig("summary", "total_duration_minutes")
    assert_equal [ "shared", "shared" ], json_body["items"].map { |i| i["task_kind"] }

    # 2) Risky custom task text is rejected by WechatGateway before persisting
    post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/custom_tasks",
      params: {
        homework_date: today,
        subject: "数学",
        title: "违规代写保过练习",
        estimated_minutes: 15
      },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # 3) Tutor A adds a personalized add-on task for Lele only
    post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/custom_tasks",
      params: {
        homework_date: today,
        subject: "数学",
        title: "专项加餐：两位数乘法错题重做 5 道",
        estimated_minutes: 15
      },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :created
    custom_task_id = json_body.dig("task", "task_id")
    assert custom_task_id.present?
    assert_equal "custom", json_body.dig("task", "task_kind")
    assert_equal 3, json_body["items"].size
    assert_equal 3, json_body.dig("summary", "total_count")
    assert_equal 1, json_body.dig("summary", "custom_count")

    # 4) Tutor A marks one shared class item as exempt ("今日免做") for Lele
    patch "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/progress",
      params: {
        homework_date: today,
        homework_item_id: fixture[:hw_english].id,
        exempt: true
      },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :ok
    assert_equal true, json_body.dig("task", "exempt")
    assert_equal "今日免做", json_body.dig("task", "status_label")
    assert_equal 1, json_body.dig("summary", "exempt_count")
    assert_equal 2, json_body.dig("summary", "total_count")

    # 5) Classmate Haoyu in the same SchoolClass is completely unaffected (still 2 shared items, 0 custom, 0 exempt)
    get "/api/v1/tutor/students/#{fixture[:stu_haoyu].id}/homework",
      params: { date: today },
      headers: auth_headers(fixture[:tutor_a2_token])
    assert_response :ok
    assert_equal 2, json_body["items"].size
    assert_equal 2, json_body.dig("summary", "total_count")
    assert_equal 0, json_body.dig("summary", "exempt_count")
    assert_equal 0, json_body.dig("summary", "custom_count")
    assert json_body["items"].none? { |i| i["exempt"] }

    # 6) Tutor A removes Lele's custom task
    delete "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/custom_tasks/#{custom_task_id}",
      headers: auth_headers(fixture[:tutor_a1_token])
    assert_response :ok
    assert_equal 2, json_body["items"].size
    assert_equal 1, json_body.dig("summary", "total_count")
    assert_equal 0, json_body.dig("summary", "custom_count")

    # 7) Expired student cannot receive custom tasks even with a backdated homework_date (422)
    post "/api/v1/tutor/students/#{fixture[:stu_expired].id}/homework/custom_tasks",
      params: { homework_date: (Date.current - 5.days).iso8601, subject: "语文", title: "回溯日期试探", estimated_minutes: 10 },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]

    # 8) Cross-campus Tutor B is strictly blocked (403)
    post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/custom_tasks",
      params: { homework_date: today, subject: "数学", title: "跨校区试探", estimated_minutes: 10 },
      headers: auth_headers(fixture[:tutor_b_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]
  end

  test "tutor toggles 4-state statuses, records quick durations, runs stopwatch start/stop, and shares live summary across tutors" do
    fixture = setup_homework_fixture
    today = Date.current.iso8601

    # 1) Add one custom task so Lele has 3 active tasks (2 shared + 1 custom)
    post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/custom_tasks",
      params: { homework_date: today, subject: "语文", title: "听写本课 10 个易错词", estimated_minutes: 10 },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :created
    custom_task_id = json_body.dig("task", "task_id")

    # 2) Quick duration tag (30 min) + status progression (in_progress -> completed -> corrected) on shared math item
    patch "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/progress",
      params: { homework_date: today, homework_item_id: fixture[:hw_math].id, duration_minutes: 30 },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :ok
    assert_equal 30, json_body.dig("task", "duration_minutes")
    assert_equal "in_progress", json_body.dig("task", "status")
    assert_equal 30, json_body.dig("summary", "total_duration_minutes")

    patch "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/progress",
      params: { homework_date: today, homework_item_id: fixture[:hw_math].id, status: "completed" },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :ok
    assert_equal "completed", json_body.dig("task", "status")
    assert_equal 1, json_body.dig("summary", "completed_count")

    patch "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/progress",
      params: { homework_date: today, homework_item_id: fixture[:hw_math].id, status: "corrected" },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :ok
    assert_equal "corrected", json_body.dig("task", "status")
    assert_equal 1, json_body.dig("summary", "completed_count")
    assert_equal 1, json_body.dig("summary", "corrected_count")

    base_time = Time.current.change(usec: 0)

    # 3) Stopwatch start on shared english item -> timer_running: true, advances not_started -> in_progress
    travel_to(base_time) do
      post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/timer/start",
        params: { homework_date: today, homework_item_id: fixture[:hw_english].id },
        headers: auth_headers(fixture[:tutor_a1_token]),
        as: :json
      assert_response :ok
      assert_equal true, json_body.dig("task", "timer_running")
      assert_equal "in_progress", json_body.dig("task", "status")
      assert_equal "shared_#{fixture[:hw_english].id}", json_body.dig("summary", "active_timer_task_key")
    end

    # 4) After 8 minutes, starting stopwatch on custom task auto-stops english timer & banks 8 minutes
    travel_to(base_time + 8.minutes) do
      post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/timer/start",
        params: { homework_date: today, task_id: custom_task_id },
        headers: auth_headers(fixture[:tutor_a1_token]),
        as: :json
      assert_response :ok
      assert_equal true, json_body.dig("task", "timer_running")
      assert_equal "custom_#{custom_task_id}", json_body.dig("summary", "active_timer_task_key")

      english_row = json_body["items"].find { |i| i["homework_item_id"] == fixture[:hw_english].id }
      assert_equal false, english_row["timer_running"]
      assert_equal 8, english_row["duration_minutes"]
    end

    # 5) 12 minutes later (20 minutes from base_time), another same-campus Tutor B stops the custom timer & marks completed
    travel_to(base_time + 20.minutes) do
      post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/timer/stop",
        params: { homework_date: today, task_id: custom_task_id, mark_completed: true },
        headers: auth_headers(fixture[:tutor_a2_token]),
        as: :json
      assert_response :ok
      assert_equal false, json_body.dig("task", "timer_running")
      assert_equal 12, json_body["added_minutes"]
      assert_equal 12, json_body.dig("task", "duration_minutes")
      assert_equal "completed", json_body.dig("task", "status")
      assert_nil json_body.dig("summary", "active_timer_task_key")

      # Live summary verified across tutors: 2 completed/corrected out of 3, total 30 + 8 + 12 = 50 min
      get "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework",
        params: { date: today },
        headers: auth_headers(fixture[:tutor_a2_token])
      assert_response :ok
      assert_equal 3, json_body.dig("summary", "total_count")
      assert_equal 2, json_body.dig("summary", "completed_count")
      assert_equal 1, json_body.dig("summary", "corrected_count")
      assert_equal 50, json_body.dig("summary", "total_duration_minutes")
      assert_equal 67, json_body.dig("summary", "completion_rate_percent")

      # Reusable domain summary matches HTTP summary identically (for Ticket 08 DailyReport)
      domain_summary = Homework::StudentTaskManager.daily_summary(
        student: fixture[:stu_lele],
        homework_date: Date.iso8601(today)
      )
      assert_equal 50, domain_summary[:total_duration_minutes]
      assert_equal 2, domain_summary[:completed_count]
    end

    # 6) Stopping a non-running timer returns 422 timer_not_running
    post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/timer/stop",
      params: { homework_date: today, task_id: custom_task_id },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "timer_not_running", json_body["code"]

    # 7) Starting timer OR setting duration on an exempt task returns 422 task_exempt
    patch "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/progress",
      params: { homework_date: today, homework_item_id: fixture[:hw_english].id, exempt: true },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :ok

    post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/timer/start",
      params: { homework_date: today, homework_item_id: fixture[:hw_english].id },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "task_exempt", json_body["code"]

    patch "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/progress",
      params: { homework_date: today, homework_item_id: fixture[:hw_english].id, duration_minutes: 15 },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "task_exempt", json_body["code"]

    # 8) Setting quick duration on a running timer stops the stopwatch cleanly (no double-counting)
    post "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/timer/start",
      params: { homework_date: today, task_id: custom_task_id },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :ok
    assert_equal true, json_body.dig("task", "timer_running")

    patch "/api/v1/tutor/students/#{fixture[:stu_lele].id}/homework/progress",
      params: { homework_date: today, task_id: custom_task_id, duration_minutes: 25 },
      headers: auth_headers(fixture[:tutor_a1_token]),
      as: :json
    assert_response :ok
    assert_equal false, json_body.dig("task", "timer_running")
    assert_equal 25, json_body.dig("task", "duration_minutes")
  end

  private

  def setup_homework_fixture
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800009500")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800009509")

    class_a1 = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    group_a1 = campus_a.care_groups.create!(name: "中高年级一组", grade_band_description: "3-6年级")
    group_a2 = campus_a.care_groups.create!(name: "中高年级二组", grade_band_description: "3-6年级")
    group_b1 = campus_b.care_groups.create!(name: "分校组", grade_band_description: "1-6年级")

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800009501", care_group: group_a1
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "周老师", phone_number: "13800009502", care_group: group_a2
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800009503", care_group: group_b1
    )

    tutor_a1 = User.find_by!(phone_number: "13800009501")

    stu_lele = Student.create!(
      campus: campus_a, school_class: class_a1, care_group: group_a1,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 20.days
    )
    stu_haoyu = Student.create!(
      campus: campus_a, school_class: class_a1, care_group: group_a2,
      full_name: "林浩宇", nickname: "浩宇", grade: 3, care_expires_on: Date.current + 15.days
    )
    stu_expired = Student.create!(
      campus: campus_a, school_class: class_a1, care_group: group_a1,
      full_name: "赵过期", nickname: "过期", grade: 3, care_expires_on: Date.current - 3.days
    )

    hw_list = SchoolHomeworkList.create!(
      campus: campus_a,
      school_class: class_a1,
      homework_date: Date.current,
      created_by_user: tutor_a1,
      updated_by_user: tutor_a1
    )
    hw_math = hw_list.homework_items.create!(
      subject: "数学",
      title: "课本 P42 两位数乘两位数竖式计算第 1-8 题",
      estimated_minutes: 20,
      position: 1,
      source: HomeworkItem::SOURCE_MANUAL,
      created_by_user: tutor_a1
    )
    hw_english = hw_list.homework_items.create!(
      subject: "英语",
      title: "Unit 4 课文跟读打卡 2 遍",
      estimated_minutes: 15,
      position: 2,
      source: HomeworkItem::SOURCE_MANUAL,
      created_by_user: tutor_a1
    )

    {
      campus_a: campus_a,
      class_a1: class_a1,
      stu_lele: stu_lele,
      stu_haoyu: stu_haoyu,
      stu_expired: stu_expired,
      hw_math: hw_math,
      hw_english: hw_english,
      tutor_a1_token: login_as_phone("13800009501"),
      tutor_a2_token: login_as_phone("13800009502"),
      tutor_b_token: login_as_phone("13800009503")
    }
  end
end
