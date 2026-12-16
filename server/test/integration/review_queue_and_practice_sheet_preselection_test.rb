require "test_helper"

class ReviewQueueAndPracticeSheetPreselectionTest < ActionDispatch::IntegrationTest
  test "moving mistake to corrected_on_site schedules 3-day review stage 1, returning to pending clears schedule, direct mastered sets stage 4, and parent view stays gentle without overdue anxiety fields" do
    base_date = Date.new(2026, 12, 1)
    fixture = nil
    student = nil
    mistake_id = nil

    travel_to base_date.in_time_zone.change(hour: 18, min: 0) do
      fixture = setup_review_queue_fixture(today: base_date)
      student = fixture[:stu_a1]

      # 1) Create a manual mistake (defaults to pending_correction, unscheduled stage 0)
      post "/api/v1/staff/students/#{student.id}/mistakes",
        params: {
          subject: "数学",
          question_summary: "45 × 18 竖式计算错算成 710。",
          knowledge_tags: [ "三年级数学", "两位数乘两位数" ],
          cause_diagnosis: "十位相乘漏加进位",
          recorded_date: base_date.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      mistake = json_body["mistake"]
      mistake_id = mistake["id"]
      assert_equal "pending_correction", mistake["status"]
      assert_equal 0, mistake["review_stage"]
      assert_nil mistake["next_review_on"]
      assert_equal "unscheduled", mistake["review_state"]
      assert_equal false, mistake["is_review_due"]
      assert_equal false, mistake["is_review_overdue"]
      assert_equal 0, mistake["overdue_days"]

      # 2) Transition pending_correction -> corrected_on_site auto-schedules stage 1 at +3 days
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{mistake_id}/status",
        params: { status: "corrected_on_site" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      updated = json_body["mistake"]
      assert_equal "corrected_on_site", updated["status"]
      assert_equal 1, updated["review_stage"]
      assert_equal "待 3 天复测", updated["review_stage_label"]
      assert_equal 3, updated["review_interval_days"]
      assert_equal (base_date + 3.days).iso8601, updated["next_review_on"]
      assert_equal "upcoming", updated["review_state"]
      assert_equal false, updated["is_review_due"]
    end

    # Repeat status PATCH next day on already-scheduled corrected_on_site keeps single active schedule
    travel_to (base_date + 1.day).in_time_zone.change(hour: 18, min: 0) do
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{mistake_id}/status",
        params: { status: "corrected_on_site" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal 1, json_body.dig("mistake", "review_stage")
      assert_equal (base_date + 3.days).iso8601, json_body.dig("mistake", "next_review_on")
    end

    # 3) Parent view on overdue day shows gentle positive progress only (no overdue countdown / retry leak)
    travel_to (base_date + 6.days).in_time_zone.change(hour: 19, min: 0) do
      get "/api/v1/parent/students/#{student.id}/mistakes",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      parent_mistake = json_body["mistakes"].find { |m| m["id"] == mistake_id }
      assert_not_nil parent_mistake
      assert_equal "当场已订正", parent_mistake["status_label"]
      assert_equal "已订正 · 待复测验证", parent_mistake["review_progress_label"]
      assert_not parent_mistake.key?("next_review_on")
      assert_not parent_mistake.key?("overdue_days")
      assert_not parent_mistake.key?("is_review_overdue")
      assert_not parent_mistake.key?("is_review_due")
      assert_not parent_mistake.key?("review_retry_count")
      assert_not parent_mistake.key?("review_state")

      # 4) Transition back to pending_correction clears active schedule
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{mistake_id}/status",
        params: { status: "pending_correction" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "pending_correction", json_body.dig("mistake", "status")
      assert_equal 0, json_body.dig("mistake", "review_stage")
      assert_nil json_body.dig("mistake", "next_review_on")
      assert_equal "unscheduled", json_body.dig("mistake", "review_state")
    end

    # 5) Edit endpoint updating status to corrected_on_site also goes through sole-writer hook
    travel_to base_date.in_time_zone.change(hour: 19, min: 0) do
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{mistake_id}",
        params: { status: "corrected_on_site" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal 1, json_body.dig("mistake", "review_stage")
      assert_equal (base_date + 3.days).iso8601, json_body.dig("mistake", "next_review_on")

      # 6) Direct transition to mastered sets review_stage = 4 and clears next_review_on
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{mistake_id}/status",
        params: { status: "mastered" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "mastered", json_body.dig("mistake", "status")
      assert_equal 4, json_body.dig("mistake", "review_stage")
      assert_nil json_body.dig("mistake", "next_review_on")
      assert_equal "mastered", json_body.dig("mistake", "review_state")
    end
  end

  test "daily sweep and staff review_queue endpoint aggregate due and overdue items deterministically, sort by student and overdue duration, filter by campus/care_group/student/subject/overdue_only, and strictly exclude expired and archived students" do
    day0 = Date.new(2026, 12, 1)
    fixture = nil
    m_a1_old = nil
    m_a1_new = nil
    m_a2_due = nil
    m_b1_due = nil

    # Day 0: seed corrected mistakes for stu_a1 (math), stu_expired (math), stu_archived (math), and stu_b1 (english)
    travel_to day0.in_time_zone.change(hour: 18, min: 0) do
      fixture = setup_review_queue_fixture(today: day0)

      m_a1_old = create_and_correct_mistake!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        subject: "数学", summary: "两位数乘法进位遗漏（最早错题）", date: day0
      )
      create_and_correct_mistake!(
        student: fixture[:stu_expired], token: fixture[:tutor_a_token],
        subject: "数学", summary: "已到期学员历史错题（应被排除）", date: day0
      )
      create_and_correct_mistake!(
        student: fixture[:stu_archived], token: fixture[:tutor_a_token],
        subject: "数学", summary: "已归档学员历史错题（应被排除）", date: day0
      )
      m_b1_due = create_and_correct_mistake!(
        student: fixture[:stu_b1], token: fixture[:tutor_b_token],
        subject: "英语", summary: "分校学员一般现在时单三漏加 es", date: day0
      )

      # Transition stu_expired to expired and stu_archived to archived BEFORE due dates arrive
      fixture[:stu_expired].update!(care_expires_on: day0 - 1.day)
      fixture[:stu_archived].archive!
    end

    # Day 2 (before +3 day due date): nothing is due yet
    travel_to (day0 + 2.days).in_time_zone.change(hour: 9, min: 0) do
      sweep_before = Mistakes::ReviewQueueSweepJob.perform_now(today: day0 + 2.days)
      assert_equal (day0 + 2.days).iso8601, sweep_before[:sweep_date]
      assert_equal 0, sweep_before[:due_total_count]

      get "/api/v1/staff/review_queue",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 0, json_body.dig("summary", "due_total_count")
      assert_equal [], json_body["items"]
    end

    # Day 3: create a second corrected mistake for stu_a1 (语文 -> due Day 6) and stu_a2 (语文 -> due Day 6)
    travel_to (day0 + 3.days).in_time_zone.change(hour: 18, min: 0) do
      # On Day 3, m_a1_old is due TODAY (overdue_days: 0)
      get "/api/v1/staff/review_queue",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal (day0 + 3.days).iso8601, json_body["date"]
      assert_equal 1, json_body.dig("summary", "due_total_count")
      assert_equal 1, json_body.dig("summary", "due_today_count")
      assert_equal 0, json_body.dig("summary", "overdue_count")
      assert_equal [ m_a1_old ], json_body["items"].map { |i| i["id"] }
      assert_equal "due_today", json_body.dig("items", 0, "review_state")
      assert_equal 0, json_body.dig("items", 0, "overdue_days")

      m_a1_new = create_and_correct_mistake!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        subject: "语文", summary: "古诗默写形近字混淆（Day 3 订正）", date: day0 + 3.days
      )
      m_a2_due = create_and_correct_mistake!(
        student: fixture[:stu_a2], token: fixture[:tutor_a_token],
        subject: "语文", summary: "五年级阅读理解中心句提炼", date: day0 + 3.days
      )
    end

    # Day 6: m_a1_old (overdue 3 days) & m_a1_new (due today) for stu_a1, m_a2_due (due today) for stu_a2,
    # m_b1_due (overdue 3 days) for stu_b1. Expired & archived students MUST be excluded.
    day6 = day0 + 6.days
    travel_to day6.in_time_zone.change(hour: 10, min: 0) do
      sweep_result = Mistakes::ReviewQueueSweepJob.perform_now(today: day6)
      assert_equal day6.iso8601, sweep_result[:sweep_date]
      assert_equal 4, sweep_result[:due_total_count]
      assert_equal 2, sweep_result[:due_today_count]
      assert_equal 2, sweep_result[:overdue_count]
      assert_equal 3, sweep_result[:eligible_student_count]

      # Tutor A sees only Campus A's 2 in-care students (3 items), sorted by student urgency & overdue duration DESC
      get "/api/v1/staff/review_queue",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 3, json_body.dig("summary", "due_total_count")
      assert_equal 2, json_body.dig("summary", "due_today_count")
      assert_equal 1, json_body.dig("summary", "overdue_count")
      assert_equal 2, json_body.dig("summary", "student_count")

      student_ids = json_body["students"].map { |g| g.dig("student", "id") }
      assert_equal [ fixture[:stu_a1].id, fixture[:stu_a2].id ], student_ids
      assert_not_includes student_ids, fixture[:stu_expired].id
      assert_not_includes student_ids, fixture[:stu_archived].id
      assert_not_includes student_ids, fixture[:stu_b1].id

      # Within stu_a1, overdue item (3 days overdue) strictly precedes due_today item (0 days overdue)
      stu_a1_group = json_body["students"].first
      assert_equal [ m_a1_old, m_a1_new ], stu_a1_group["items"].map { |i| i["id"] }
      assert_equal 3, stu_a1_group["max_overdue_days"]
      assert_equal [ m_a1_old, m_a1_new ], stu_a1_group["preselected_mistake_ids"]
      assert_equal [ m_a1_old, m_a1_new, m_a2_due ], json_body["items"].map { |i| i["id"] }
      assert_equal 3, json_body.dig("items", 0, "overdue_days")
      assert_equal true, json_body.dig("items", 0, "is_review_overdue")
      assert_equal 0, json_body.dig("items", 1, "overdue_days")
      assert_equal false, json_body.dig("items", 1, "is_review_overdue")

      # Filter: overdue_only=true returns only m_a1_old
      get "/api/v1/staff/review_queue",
        params: { overdue_only: true },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal [ m_a1_old ], json_body["items"].map { |i| i["id"] }

      # Filter: care_group_id=group_a2 returns only stu_a2's item
      get "/api/v1/staff/review_queue",
        params: { care_group_id: fixture[:group_a2].id },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal [ m_a2_due ], json_body["items"].map { |i| i["id"] }

      # Filter: subject=语文 returns m_a1_new & m_a2_due
      get "/api/v1/staff/review_queue",
        params: { subject: "语文" },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal [ m_a1_new, m_a2_due ], json_body["items"].map { |i| i["id"] }

      # Filter: student_id for expired student returns empty list (never leaks expired student into active queue)
      get "/api/v1/staff/review_queue",
        params: { student_id: fixture[:stu_expired].id },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 0, json_body.dig("summary", "due_total_count")
      assert_equal [], json_body["items"]

      # Filter: deterministic historical date query (Day 3) returns only m_a1_old as due_today
      get "/api/v1/staff/review_queue",
        params: { date: (day0 + 3.days).iso8601 },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal [ m_a1_old ], json_body["items"].map { |i| i["id"] }
      assert_equal 0, json_body.dig("items", 0, "overdue_days")

      # Manager can query across authorized campuses and filter by campus_id=campus_b
      get "/api/v1/staff/review_queue",
        params: { campus_id: fixture[:campus_b].id },
        headers: auth_headers(fixture[:manager_token])
      assert_response :ok
      assert_equal [ m_b1_due ], json_body["items"].map { |i| i["id"] }

      # Verify recurring.yml registers Mistakes::ReviewQueueSweepJob
      recurring_config = YAML.load_file(Rails.root.join("config/recurring.yml"))
      sweep_entry = recurring_config.dig("production", "mistake_review_queue_daily_sweep")
      assert_equal "Mistakes::ReviewQueueSweepJob", sweep_entry["class"]
    end
  end

  test "review_queue strictly enforces Access::Scope 403 isolation across campuses and rejects parents, guests, and unauthenticated callers" do
    today = Date.new(2026, 12, 10)

    travel_to today.in_time_zone.change(hour: 18, min: 0) do
      fixture = setup_review_queue_fixture(today: today)

      # Unauthenticated -> 401
      get "/api/v1/staff/review_queue"
      assert_response :unauthorized
      assert_equal "unauthenticated", json_body["code"]

      # Parent -> 403 forbidden_role
      get "/api/v1/staff/review_queue",
        headers: auth_headers(fixture[:mom_token])
      assert_response :forbidden
      assert_equal "forbidden_role", json_body["code"]

      # Guest -> 403 guest_access_denied
      get "/api/v1/staff/review_queue",
        headers: auth_headers(fixture[:guest_token])
      assert_response :forbidden
      assert_equal "guest_access_denied", json_body["code"]

      # Cross-campus Tutor A requesting Campus B by campus_id, care_group_id, or student_id -> 403 campus_access_denied
      get "/api/v1/staff/review_queue",
        params: { campus_id: fixture[:campus_b].id },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      get "/api/v1/staff/review_queue",
        params: { care_group_id: fixture[:group_b1].id },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      get "/api/v1/staff/review_queue",
        params: { student_id: fixture[:stu_b1].id },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      # Cross-campus Tutor B requesting Campus A -> 403 campus_access_denied
      get "/api/v1/staff/review_queue",
        params: { campus_id: fixture[:campus_a].id },
        headers: auth_headers(fixture[:tutor_b_token])
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]
    end
  end

  test "staff mistake book surfaces due review summary with top-pinned due mistakes and PracticeSheets auto-preselects due items capped at 10 to generate a valid A4 PDF while preserving backward-compatible validation" do
    day0 = Date.new(2026, 12, 1)
    fixture = nil
    due_overdue_id = nil
    due_today_id = nil
    pending_newest_id = nil
    extra_due_ids = []

    travel_to day0.in_time_zone.change(hour: 18, min: 0) do
      fixture = setup_review_queue_fixture(today: day0)

      # Seed 1 earliest corrected mistake (due Day 3 -> overdue by 3 days on Day 6)
      due_overdue_id = create_and_correct_mistake!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        subject: "数学", summary: "最早订正：两位数乘法连续进位漏加", date: day0
      )
    end

    # Day 3: seed 1 due-today mistake (due Day 6) plus 10 more due mistakes for cap-at-10 verification on stu_a2
    travel_to (day0 + 3.days).in_time_zone.change(hour: 18, min: 0) do
      due_today_id = create_and_correct_mistake!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        subject: "语文", summary: "次早订正：古诗形近字混淆", date: day0 + 3.days
      )

      12.times do |idx|
        extra_due_ids << create_and_correct_mistake!(
          student: fixture[:stu_a2], token: fixture[:tutor_a_token],
          subject: "数学", summary: "高年段批量复测错题 ##{idx + 1}", date: day0 + 3.days
        )
      end
    end

    day6 = day0 + 6.days
    travel_to day6.in_time_zone.change(hour: 18, min: 0) do
      # Seed a newer pending_correction mistake on Day 6 (should sort AFTER due/overdue mistakes on staff_index)
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes",
        params: {
          subject: "英语",
          question_summary: "今日新错题：一般现在时漏加 s",
          knowledge_tags: [ "三年级英语", "一般现在时" ],
          cause_diagnosis: "主语单三未变位",
          recorded_date: day6.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      pending_newest_id = json_body.dig("mistake", "id")

      # 1) Staff mistakes index returns review_queue summary + preselected IDs and pins due/overdue items first
      get "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      rq = json_body["review_queue"]
      assert_not_nil rq
      assert_equal day6.iso8601, rq["as_of_date"]
      assert_equal 2, rq["due_total_count"]
      assert_equal 1, rq["due_today_count"]
      assert_equal 1, rq["overdue_count"]
      assert_equal 3, rq["max_overdue_days"]
      assert_equal [ due_overdue_id, due_today_id ], rq["preselected_review_mistake_ids"]
      assert_equal [ due_overdue_id, due_today_id, pending_newest_id ], json_body["mistakes"].map { |m| m["id"] }

      # 2) Backward compatibility: explicit empty mistake_ids WITHOUT use_review_queue_defaults still returns 422
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets",
        params: { mistake_ids: [], practice_date: day6.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "invalid_mistake_selection", json_body["code"]

      # 3) Explicit mixed mistake_ids prioritizes due/overdue mistakes at the front
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets",
        params: {
          mistake_ids: [ pending_newest_id, due_today_id, due_overdue_id ],
          question_count: 6,
          practice_date: day6.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      mixed_sheet = json_body["practice_sheet"]
      assert_equal "ready", mixed_sheet["status"]
      assert_equal [ due_overdue_id, due_today_id, pending_newest_id ], mixed_sheet["source_mistake_ids"]
      assert_equal [ due_overdue_id, due_today_id, pending_newest_id ], mixed_sheet["source_mistakes"].map { |m| m["id"] }

      # 4) use_review_queue_defaults: true auto-preselects due/overdue items and generates a valid non-empty A4 PDF
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets",
        params: {
          use_review_queue_defaults: true,
          question_count: 6,
          practice_date: day6.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      auto_sheet = json_body["practice_sheet"]
      assert_equal "ready", auto_sheet["status"]
      assert_equal [ due_overdue_id, due_today_id ], auto_sheet["source_mistake_ids"]
      assert_equal 1, auto_sheet.dig("source_mistakes", 0, "review_stage")
      assert_equal true, auto_sheet.dig("source_mistakes", 0, "is_review_overdue")
      assert auto_sheet.dig("pdf_file", "signed_url").present?

      get auto_sheet.dig("pdf_file", "signed_url")
      assert_response :ok
      pdf_bytes = response.body.b
      assert pdf_bytes.start_with?("%PDF-1."), "Expected valid PDF binary header"
      assert_includes pdf_bytes, "595.28", "Expected A4 width MediaBox"
      assert_includes pdf_bytes, "841.89", "Expected A4 height MediaBox"
      assert_operator pdf_bytes.bytesize, :>, 1000

      # 5) When student has >10 due mistakes (12), auto-preselection caps cleanly at PracticeSheet::MAX_MISTAKES (10)
      get "/api/v1/staff/students/#{fixture[:stu_a2].id}/practice_sheets",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 12, json_body.dig("review_queue", "due_total_count")
      assert_equal PracticeSheet::MAX_MISTAKES, json_body.dig("review_queue", "preselected_review_mistake_ids").size

      post "/api/v1/staff/students/#{fixture[:stu_a2].id}/practice_sheets",
        params: {
          use_review_queue_defaults: true,
          question_count: 8,
          practice_date: day6.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      capped_sheet = json_body["practice_sheet"]
      assert_equal "ready", capped_sheet["status"]
      assert_equal PracticeSheet::MAX_MISTAKES, capped_sheet["source_mistake_ids"].size
      assert_equal extra_due_ids.first(PracticeSheet::MAX_MISTAKES), capped_sheet["source_mistake_ids"]

      # 6) Expired student shows empty review_queue summary and cannot generate practice sheet
      fixture[:stu_a1].update!(care_expires_on: day6 - 1.day)
      get "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 0, json_body.dig("review_queue", "due_total_count")
      assert_equal [], json_body.dig("review_queue", "preselected_review_mistake_ids")

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets",
        params: { use_review_queue_defaults: true, practice_date: day6.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]
    end
  end

  private

  def create_and_correct_mistake!(student:, token:, subject:, summary:, date:)
    post "/api/v1/staff/students/#{student.id}/mistakes",
      params: {
        subject: subject,
        question_summary: summary,
        knowledge_tags: [ "#{student.grade}年级#{subject}", "核心错题" ],
        cause_diagnosis: "审题遗漏关键条件",
        recorded_date: date.iso8601
      },
      headers: auth_headers(token),
      as: :json
    assert_response :created
    mistake_id = json_body.dig("mistake", "id")

    patch "/api/v1/staff/students/#{student.id}/mistakes/#{mistake_id}/status",
      params: { status: "corrected_on_site" },
      headers: auth_headers(token),
      as: :json
    assert_response :ok
    mistake_id
  end

  def setup_review_queue_fixture(today: Date.current)
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800008800")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800008809")

    class_a3 = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    class_a5 = campus_a.school_classes.create!(school_name: "实验小学", grade: 5, class_number: 1)
    class_b3 = campus_b.school_classes.create!(school_name: "东城小学", grade: 3, class_number: 1)

    group_a1 = campus_a.care_groups.create!(name: "低年段晚托组", grade_band_description: "1-3年级")
    group_a2 = campus_a.care_groups.create!(name: "高年段晚托组", grade_band_description: "4-6年级")
    group_b1 = campus_b.care_groups.create!(name: "分校晚托组", grade_band_description: "1-6年级")

    manager = User.create!(phone_number: "13800009510", display_name: "王店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800009511", care_group: group_a1
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800009512", care_group: group_b1
    )

    stu_a1 = Student.create!(
      campus: campus_a, school_class: class_a3, care_group: group_a1,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: today + 60.days
    )
    stu_a2 = Student.create!(
      campus: campus_a, school_class: class_a5, care_group: group_a2,
      full_name: "林朵朵", nickname: "朵朵", grade: 5, care_expires_on: today + 60.days
    )
    stu_expired = Student.create!(
      campus: campus_a, school_class: class_a3, care_group: group_a1,
      full_name: "周小芽", nickname: "小芽", grade: 3, care_expires_on: today + 30.days
    )
    stu_archived = Student.create!(
      campus: campus_a, school_class: class_a3, care_group: group_a1,
      full_name: "赵安安", nickname: "安安", grade: 3, care_expires_on: today + 30.days
    )
    stu_b1 = Student.create!(
      campus: campus_b, school_class: class_b3, care_group: group_b1,
      full_name: "吴天天", nickname: "天天", grade: 3, care_expires_on: today + 60.days
    )

    mom = User.create!(phone_number: "13800009521", display_name: "乐乐妈妈")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_a1, user: mom, relation_label: "妈妈", is_primary: true)

    {
      campus_a: campus_a,
      campus_b: campus_b,
      group_a1: group_a1,
      group_a2: group_a2,
      group_b1: group_b1,
      stu_a1: stu_a1,
      stu_a2: stu_a2,
      stu_expired: stu_expired,
      stu_archived: stu_archived,
      stu_b1: stu_b1,
      manager_token: login_as_phone("13800009510"),
      tutor_a_token: login_as_phone("13800009511"),
      tutor_b_token: login_as_phone("13800009512"),
      mom_token: login_as_phone("13800009521"),
      guest_token: login_as_phone("13800009599")
    }
  end
end
