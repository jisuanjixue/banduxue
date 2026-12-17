require "test_helper"

class ThreeTierLearningMemoryAndDualZoneProfileTest < ActionDispatch::IntegrationTest
  VALID_PNG = WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES

  test "mistake creation, extraction, updates, and review settlements incrementally maintain L2 snapshots with traceable L2 to L1 audit chain" do
    day0 = Date.new(2026, 12, 1)
    fixture = nil
    m_math_1 = nil
    m_math_2 = nil
    m_cn_1 = nil

    travel_to day0.in_time_zone.change(hour: 18, min: 0) do
      fixture = setup_memory_fixture(today: day0)
      student = fixture[:stu_a1]

      # 1) Create two Math mistakes sharing the same core knowledge tag ("两位数乘两位数")
      #    and one Chinese mistake ("形近字辨析")
      m_math_1 = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数乘两位数", "连续进位" ],
        question_summary: "38 × 26 竖式十位漏加进位 4",
        cause_diagnosis: "未标注进位小数字",
        recorded_date: day0
      )
      m_math_2 = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "三年级数学", "两位数乘两位数" ],
        question_summary: "47 × 35 竖式对齐错位",
        cause_diagnosis: "数位未对齐导致求和偏小",
        recorded_date: day0
      )
      m_cn_1 = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "语文",
        knowledge_tags: [ "3年级语文", "形近字辨析" ],
        question_summary: "晴天写成睛天",
        cause_diagnosis: "日字旁与目字旁混淆",
        recorded_date: day0
      )

      # Also verify AI vision mistake extraction incrementally syncs L2 snapshots
      photo = Rack::Test::UploadedFile.new(
        StringIO.new(VALID_PNG), "image/png", true, original_filename: "math_extract_l2.png"
      )
      post "/api/v1/staff/students/#{student.id}/mistake_extractions",
        params: { file: photo, recorded_date: day0.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :created
      assert json_body["created_mistakes"].size >= 2

      # Query L2 snapshots via profile endpoint
      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok

      snapshots = json_body["l2_snapshots"]
      math_snap = snapshots.find { |s| s["subject"] == "数学" && s["knowledge_label"] == "两位数乘两位数" }
      assert_not_nil math_snap, "Expected Math 两位数乘两位数 L2 snapshot to exist"
      assert_equal "重点跟进", math_snap["mastery_tier_label"]
      # 2 manual + 1 extracted from FakeAdapter (grade 3 emits 两位数乘两位数)
      assert_equal 3, math_snap["total_mistakes_count"]
      assert_equal 0, math_snap["review_pass_count"]
      assert_equal 0, math_snap["review_fail_count"]
      assert_includes math_snap["evidence_mistake_ids"], m_math_1
      assert_includes math_snap["evidence_mistake_ids"], m_math_2
      initial_mastery = math_snap["mastery_score"].to_f
      assert initial_mastery < 30.0

      # 2) Move m_cn_1 to a new knowledge tag -> old bucket purged if empty, new bucket populated
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m_cn_1}",
        params: { knowledge_tags: [ "3年级语文", "古诗默写专项" ] },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert json_body["l2_snapshots"].any? { |s| s["subject"] == "语文" && s["knowledge_label"] == "古诗默写专项" }

      # 3) Mark m_math_1 and m_math_2 as corrected_on_site -> mastery_score rises
      [ m_math_1, m_math_2 ].each do |mid|
        patch "/api/v1/staff/students/#{student.id}/mistakes/#{mid}/status",
          params: { status: "corrected_on_site" },
          headers: auth_headers(fixture[:tutor_a_token]),
          as: :json
        assert_response :ok
      end

      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      after_correct_snap = json_body["l2_snapshots"].find { |s| s["subject"] == "数学" && s["knowledge_label"] == "两位数乘两位数" }
      assert after_correct_snap["mastery_score"].to_f > initial_mastery
    end

    # 4) Day 3: reverse-tick PracticeSheet settlement (m_math_1 passes, m_math_2 fails) + manual review pass
    day3 = day0 + 3.days
    travel_to day3.in_time_zone.change(hour: 19, min: 0) do
      student = fixture[:stu_a1]

      post "/api/v1/staff/students/#{student.id}/practice_sheets",
        params: { mistake_ids: [ m_math_1, m_math_2 ], question_count: 5, practice_date: day3.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      sheet_id = json_body.dig("practice_sheet", "id")

      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/settle_reviews",
        params: { failed_mistake_ids: [ m_math_2 ], idempotency_key: "l2-sync-sheet-day3" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      settled_event_ids = json_body["events"].map { |e| e["id"] }

      # Also record a single-mistake manual review pass on m_math_1
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m_math_1}/review",
        params: { outcome: "passed", review_date: day3.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      manual_event_id = json_body.dig("event", "id")

      # Verify L2 snapshot updated with exact pass/fail counts & L1 event IDs
      get "/api/v1/staff/students/#{student.id}/learning_memory_audit",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok

      math_audit = json_body["l2_snapshots"].find { |s| s["subject"] == "数学" && s["knowledge_label"] == "两位数乘两位数" }
      assert_not_nil math_audit
      assert_equal 2, math_audit["review_pass_count"]
      assert_equal 1, math_audit["review_fail_count"]
      settled_event_ids.each { |eid| assert_includes math_audit["evidence_event_ids"], eid }
      assert_includes math_audit["evidence_event_ids"], manual_event_id

      # Verify L2 -> L1 evidence chain resolves concrete mistakes & review events
      assert_includes math_audit["l1_mistakes"].map { |m| m["id"] }, m_math_1
      assert_includes math_audit["l1_mistakes"].map { |m| m["id"] }, m_math_2
      assert_includes math_audit["l1_review_events"].map { |e| e["id"] }, manual_event_id
      settled_event_ids.each { |eid| assert_includes math_audit["l1_review_events"].map { |e| e["id"] }, eid }
    end
  end

  test "manual notes enforce optimistic locking, content moderation, immutable revision log, and physical model-layer write-channel isolation" do
    fixture = setup_memory_fixture
    student = fixture[:stu_a1]

    # 1) Unsafe manual notes text rejected by Security::ContentModerationGuard BEFORE saving
    patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
      params: {
        manual_notes: "违规代写保过广告内容",
        expected_lock_version: 0
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]
    assert_equal 0, StudentTutoringProfileRevision.where(student_id: student.id).count

    # 2) Valid first manual notes save succeeds (lock_version 0 -> 1) and records immutable revision
    first_note = "怕当众批评，单独表扬草稿工整效果最好；连续专注上限 20 分钟，需要每 20 分钟短暂起身喝水。"
    patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
      params: {
        manual_notes: first_note,
        expected_lock_version: 0,
        change_reason: "首次晚托接班观察录入"
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal first_note, json_body.dig("manual_zone", "manual_notes")
    assert_equal 1, json_body.dig("manual_zone", "lock_version")
    assert_equal "李辅导老师", json_body.dig("manual_zone", "updated_by_name")
    assert_equal 1, json_body.dig("manual_zone", "revisions").size
    rev_id = json_body.dig("manual_zone", "revisions", 0, "id")
    assert_equal 0, json_body.dig("manual_zone", "revisions", 0, "lock_version_before")
    assert_equal 1, json_body.dig("manual_zone", "revisions", 0, "lock_version_after")
    assert_equal 0, json_body.dig("ai_zone", "ai_version")

    # 3) Stale expected_lock_version (0 instead of 1) returns HTTP 409 Conflict without overwriting
    patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
      params: {
        manual_notes: "并发旧版本覆盖尝试",
        expected_lock_version: 0
      },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :conflict
    assert_equal "stale_manual_notes_version", json_body["code"]
    assert_equal 1, json_body.dig("details", "current_lock_version")

    # 4) Manager saves with current lock_version 1 -> increments to 2 and appends second immutable revision
    second_note = "#{first_note} 数学应用题先用铅笔圈关键词。"
    patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
      params: {
        manual_notes: second_note,
        expected_lock_version: 1,
        change_reason: "店长补充审题引导策略"
      },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    assert_equal 2, json_body.dig("manual_zone", "lock_version")
    assert_equal "王店长", json_body.dig("manual_zone", "updated_by_name")
    assert_equal 2, json_body.dig("manual_zone", "revisions").size

    # 5) Strict immutability on StudentTutoringProfileRevision
    persisted_rev = StudentTutoringProfileRevision.find(rev_id)
    assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_rev.update!(new_notes: "tampered") }
    assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_rev.destroy! }
    assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_rev.delete }
    assert_raises(ActiveRecord::ReadOnlyRecord) { StudentTutoringProfileRevision.update_all(new_notes: "tampered") }
    assert_raises(ActiveRecord::ReadOnlyRecord) { StudentTutoringProfileRevision.delete_all }

    # 6) Physical write-channel isolation at the StudentTutoringProfile model layer
    profile = StudentTutoringProfile.find_by!(student_id: student.id)
    assert_raises(StudentTutoringProfile::WriteChannelViolationError) do
      profile.update!(manual_notes: "unguarded direct write")
    end
    assert_raises(StudentTutoringProfile::WriteChannelViolationError) do
      profile.update_columns(manual_notes: "sneaky update_columns")
    end
    assert_raises(StudentTutoringProfile::WriteChannelViolationError) do
      StudentTutoringProfile.where(id: profile.id).update_all(manual_notes: "sneaky update_all")
    end
    assert_raises(StudentTutoringProfile::WriteChannelViolationError) do
      profile.with_write_channel(:ai) { profile.update!(manual_notes: "ai channel hijack") }
    end
    assert_raises(StudentTutoringProfile::WriteChannelViolationError) do
      profile.with_write_channel(:manual) { profile.update!(ai_summary: { "headline" => "manual hijack" }) }
    end
    assert_raises(StudentTutoringProfile::WriteChannelViolationError) do
      profile.manual_notes = "dirty manual field before ai write"
      profile.write_ai_zone!(ai_summary: { "headline" => "should fail" }, ai_evidence_refs: [])
    end
    profile.reload
    assert_equal second_note, profile.manual_notes
    assert_equal 2, profile.manual_lock_version
  end

  test "strict Access::Scope blocks parents, guests, and cross-campus tutors with 403, parents never see L3 tags, and expired students are read-only" do
    today = Date.current
    fixture = setup_memory_fixture(today: today)
    student = fixture[:stu_a1]
    expired = fixture[:stu_expired]

    internal_sentinel = "【内部独享策略】怕当众批评，单独表扬书写工整"
    patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
      params: { manual_notes: internal_sentinel, expected_lock_version: 0 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    # Seed one sent DailyReport, one MistakeRecord, and one sent GrowthReport for Parent leakage audit
    create_mistake!(
      student: student,
      token: fixture[:tutor_a_token],
      subject: "数学",
      knowledge_tags: [ "3年级数学", "两位数乘两位数" ],
      question_summary: "42 × 18 进位漏加",
      cause_diagnosis: "未标记进位小数字",
      recorded_date: today
    )
    post "/api/v1/staff/students/#{student.id}/daily_report/generate",
      params: { report_date: today.iso8601, tutor_notes: "今天数学竖式专心订正完毕" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    post "/api/v1/staff/students/#{student.id}/daily_report/confirm_send",
      params: { report_date: today.iso8601 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    post "/api/v1/staff/students/#{student.id}/growth_reports",
      params: { period_type: "weekly", reference_date: today.iso8601 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    gr_id = json_body.dig("growth_report", "id")
    post "/api/v1/staff/students/#{student.id}/growth_reports/#{gr_id}/confirm_send",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    # All 4 staff profile/memory endpoints must reject Primary Parent, Secondary Parent, Guest, and Campus-B Tutor with 403
    [
      [ "primary_parent", fixture[:mom_token] ],
      [ "secondary_parent", fixture[:dad_token] ],
      [ "guest", fixture[:guest_token] ],
      [ "cross_campus_tutor", fixture[:tutor_b_token] ]
    ].each do |label, token|
      get "/api/v1/staff/students/#{student.id}/tutoring_profile", headers: auth_headers(token)
      assert_response :forbidden, "Expected 403 GET tutoring_profile for #{label}"

      patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
        params: { manual_notes: "unauthorized", expected_lock_version: 1 },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden, "Expected 403 PATCH manual_notes for #{label}"

      post "/api/v1/staff/students/#{student.id}/tutoring_profile/feedbacks",
        params: { insight_key: "obs_1", correction_note: "unauthorized" },
        headers: auth_headers(token),
        as: :json
      assert_response :forbidden, "Expected 403 POST feedbacks for #{label}"

      get "/api/v1/staff/students/#{student.id}/learning_memory_audit", headers: auth_headers(token)
      assert_response :forbidden, "Expected 403 GET learning_memory_audit for #{label}"
    end

    # Confirm unrequested manual refresh endpoint is not mounted
    post "/api/v1/staff/students/#{student.id}/tutoring_profile/refresh",
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :not_found

    # Parent endpoints NEVER leak manual_notes sentinel or raw L3 internal profile keys
    [
      "/api/v1/parent/students/#{student.id}/daily_overview",
      "/api/v1/parent/students/#{student.id}/daily_reports?date=#{today.iso8601}",
      "/api/v1/parent/students/#{student.id}/mistakes",
      "/api/v1/parent/students/#{student.id}/growth_reports"
    ].each do |path|
      get path, headers: auth_headers(fixture[:mom_token])
      assert_response :ok, "Parent endpoint #{path} should succeed"
      refute_includes response.body, internal_sentinel, "Parent endpoint #{path} leaked manual_notes"
      refute_includes response.body, "tutoring_profile", "Parent endpoint #{path} leaked tutoring_profile"
      refute_includes response.body, "manual_notes", "Parent endpoint #{path} leaked manual_notes key"
      refute_includes response.body, "ai_evidence_refs", "Parent endpoint #{path} leaked ai_evidence_refs"
    end

    # Expired student: read-only access allowed (readonly_frozen: true), write endpoints blocked (422)
    get "/api/v1/staff/students/#{expired.id}/tutoring_profile",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal true, json_body["readonly_frozen"]

    get "/api/v1/staff/students/#{expired.id}/learning_memory_audit",
      headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    assert_equal true, json_body["readonly_frozen"]

    patch "/api/v1/staff/students/#{expired.id}/tutoring_profile/manual_notes",
      params: { manual_notes: "尝试修改已到期学员备注", expected_lock_version: 0 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]

    post "/api/v1/staff/students/#{expired.id}/tutoring_profile/feedbacks",
      params: { insight_key: "obs_1", correction_note: "尝试已到期学员纠偏" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]

    # Backdated `today:` passed to LearningMemoryService write methods cannot bypass real-time server clock expiry guard
    staff_access = Access::Scope.new(user: fixture[:tutor_a], active_role: User::TUTOR)
    backdated = expired.care_expires_on - 1.day
    err_notes = assert_raises(DomainError) do
      Memory::LearningMemoryService.update_manual_notes!(
        access: staff_access,
        actor: fixture[:tutor_a],
        student_id: expired.id,
        manual_notes: "尝试回溯日期绕过到期守卫",
        expected_lock_version: 0,
        today: backdated
      )
    end
    assert_equal "student_not_in_care", err_notes.code

    err_fb = assert_raises(DomainError) do
      Memory::LearningMemoryService.submit_ai_feedback!(
        access: staff_access,
        actor: fixture[:tutor_a],
        student_id: expired.id,
        insight_key: "obs_1",
        correction_note: "尝试回溯日期绕过纠偏到期守卫",
        today: backdated
      )
    end
    assert_equal "student_not_in_care", err_fb.code
  end

  test "weekly AI synthesizer binds real L2/L1 evidence, incorporates L1 feedback, preserves AI summary on 15s timeout/error, blocks malicious manual_notes payloads, and skips inactive students" do
    today = Date.new(2026, 12, 16)
    travel_to today.in_time_zone.change(hour: 17, min: 15) do
      fixture = setup_memory_fixture(today: today)
      student = fixture[:stu_a1]
      expired = fixture[:stu_expired]

      archived = Student.create!(
        campus: fixture[:campus_a],
        school_class: fixture[:class_a],
        care_group: fixture[:group_a],
        full_name: "孙归档",
        nickname: "小归",
        grade: 3,
        care_expires_on: today + 30.days
      )
      archived.archive!

      # Seed existing empty profile on expired student so weekly job freezes it without calling AI
      expired_profile = Memory::LearningMemoryService.find_or_create_profile!(student: expired)
      assert_nil expired_profile.frozen_at

      # Seed Manual Zone on active student
      manual_directive = "情绪敏感怕当众批评，优先表扬草稿本步骤清晰，每20分钟提醒放松眼睛。"
      patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
        params: { manual_notes: manual_directive, expected_lock_version: 0 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      # Seed L2 snapshots + L1 review event for active student
      m1 = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数乘两位数" ],
        question_summary: "36 × 28 竖式十位漏加进位",
        cause_diagnosis: "计算习惯未标记进位小数字",
        recorded_date: today - 4.days
      )
      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m1}/status",
        params: { status: "corrected_on_site" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      post "/api/v1/staff/students/#{student.id}/mistakes/#{m1}/review",
        params: { outcome: "failed", review_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      review_event_id = json_body.dig("event", "id")

      # Seed 14-day L1 attendance, homework task, and daily report facts so weekly synthesis and audit cover full L1
      att_record = AttendanceRecord.create!(
        campus: fixture[:campus_a],
        student: student,
        care_group: fixture[:group_a],
        attendance_date: today - 1.day,
        status: AttendanceRecord::DEPARTED,
        arrived_at: (today - 1.day).in_time_zone.change(hour: 16, min: 30),
        departed_at: (today - 1.day).in_time_zone.change(hour: 19, min: 30),
        arrived_by_user: fixture[:tutor_a],
        departed_by_user: fixture[:tutor_a],
        operator_user: fixture[:tutor_a]
      )
      hw_task = StudentHomeworkTask.create!(
        campus: fixture[:campus_a],
        student: student,
        homework_date: today - 1.day,
        task_kind: StudentHomeworkTask::KIND_CUSTOM,
        subject: "数学",
        title: "陈明轩竖式乘法专项加练10题（第一实验小学3年级2班）",
        estimated_minutes: 20,
        duration_minutes: 18,
        status: StudentHomeworkTask::STATUS_COMPLETED,
        position: 1,
        created_by_user: fixture[:tutor_a],
        updated_by_user: fixture[:tutor_a]
      )
      daily_report = DailyReport.create!(
        campus: fixture[:campus_a],
        student: student,
        care_group: fixture[:group_a],
        report_date: today - 1.day,
        grade_band: DailyReport::GRADE_BAND_UPPER,
        status: DailyReport::STATUS_SENT,
        operator_user: fixture[:tutor_a],
        sent_by_user: fixture[:tutor_a],
        sent_at: (today - 1.day).in_time_zone.change(hour: 19, min: 15),
        ai_highlight: "专注完成竖式乘法订正，字迹工整",
        ai_detail: "计算速度稳步提升",
        ai_advice: "回家继续保持草稿习惯"
      )

      # 1) Weekly scheduled refresh job processes active students, aggregates full L1, and skips expired/archived with zero AI calls
      AiGateway.adapter.calls.clear
      result = Memory::WeeklyProfileRefreshJob.perform_now(reference_date: today.iso8601)
      assert_equal 2, result[:refreshed_count] # stu_a1 + stu_b1
      assert result[:skipped_inactive_count] >= 2 # stu_expired + archived
      assert_not_nil expired_profile.reload.frozen_at
      assert_equal 0, expired_profile.ai_version
      assert_nil StudentTutoringProfile.find_by(student_id: archived.id)

      # Verify ProfileSynthesizer aggregated 14d attendance, homework tasks, and daily reports (scrubbed!)
      synth_call = AiGateway.adapter.calls.find do |c|
        c.dig(:payload, :task) == :student_tutoring_profile && c.dig(:payload, :context, :student_nickname) == "轩轩"
      end
      assert_not_nil synth_call
      assert_includes synth_call.dig(:payload, :context, :l1_attendance_records).map { |a| a[:id] }, att_record.id
      assert_includes synth_call.dig(:payload, :context, :l1_homework_tasks).map { |t| t[:id] }, hw_task.id
      assert_includes synth_call.dig(:payload, :context, :l1_daily_reports).map { |r| r[:id] }, daily_report.id
      refute_includes JSON.generate(synth_call[:payload]), student.full_name
      refute_includes JSON.generate(synth_call[:payload]), fixture[:class_a].school_name

      # Verify stu_a1 L3 AI Zone populated with real L2/L1 evidence refs while manual_notes untouched
      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 1, json_body.dig("ai_zone", "ai_version")
      assert json_body.dig("ai_zone", "headline").present?
      observations = json_body.dig("ai_zone", "observations")
      assert observations.size >= 1
      first_obs = observations.first
      assert first_obs["evidence_snapshot_ids"].any?
      assert_equal manual_directive, json_body.dig("manual_zone", "manual_notes")
      assert_equal 1, json_body.dig("manual_zone", "lock_version")

      # Verify full L3 -> L2 -> L1 audit trace resolves real records and includes full read-only L1 facts
      get "/api/v1/staff/students/#{student.id}/learning_memory_audit",
        params: { insight_key: first_obs["key"] },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      trace = json_body.dig("l3_profile", "observations_trace", 0)
      assert_equal first_obs["key"], trace["key"]
      assert trace["l2_snapshots"].any?
      assert_includes trace["l1_mistakes"].map { |m| m["id"] }, m1
      assert_includes trace["l1_review_events"].map { |e| e["id"] }, review_event_id
      assert_includes json_body.dig("l1_facts", "daily_reports").map { |r| r["id"] }, daily_report.id
      assert_includes json_body.dig("l1_facts", "attendance_records").map { |a| a["id"] }, att_record.id
      assert_includes json_body.dig("l1_facts", "student_homework_tasks").map { |t| t["id"] }, hw_task.id

      # 2) Teacher submits L1 feedback -> immediately marked corrected in reads with ZERO eager AI call!
      AiGateway.adapter.calls.clear
      correction_text = "其实草稿本对齐已有明显进步，主要是横式抄回结果时看错数字。"
      post "/api/v1/staff/students/#{student.id}/tutoring_profile/feedbacks",
        params: {
          insight_key: first_obs["key"],
          feedback_type: "inaccurate",
          correction_note: correction_text
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      assert_empty AiGateway.adapter.calls, "Submitting feedback must NOT trigger an eager per-feedback AI call"
      assert_equal 1, json_body.dig("ai_zone", "ai_version")
      fb_id = json_body.dig("feedback", "id")
      assert_not_nil fb_id

      # Immutability check on StudentProfileFeedback
      persisted_fb = StudentProfileFeedback.find(fb_id)
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_fb.update!(correction_note: "tampered") }
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_fb.destroy! }
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_fb.delete }
      assert_raises(ActiveRecord::ReadOnlyRecord) { StudentProfileFeedback.update_all(correction_note: "tampered") }
      assert_raises(ActiveRecord::ReadOnlyRecord) { StudentProfileFeedback.delete_all }

      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      marked_obs = json_body.dig("ai_zone", "observations").find { |o| o["key"] == first_obs["key"] }
      assert_equal true, marked_obs["corrected"]
      assert_equal "corrected_pending_refresh", marked_obs["feedback_status"]
      assert_equal correction_text, marked_obs.dig("latest_feedback", "correction_note")

      # Verify ALL 7 supported evidence_type + evidence_id filters on learning_memory_audit
      real_snap_id = student.student_knowledge_snapshots.first.id
      [
        [ "knowledge_snapshot", real_snap_id, %w[l2_snapshots] ],
        [ "mistake_review_event", review_event_id, %w[l1_facts review_events] ],
        [ "mistake_record", m1, %w[l1_facts mistake_records] ],
        [ "profile_feedback", fb_id, %w[l1_facts profile_feedbacks] ],
        [ "daily_report", daily_report.id, %w[l1_facts daily_reports] ],
        [ "attendance_record", att_record.id, %w[l1_facts attendance_records] ],
        [ "student_homework_task", hw_task.id, %w[l1_facts student_homework_tasks] ]
      ].each do |ev_type, ev_id, target_path|
        get "/api/v1/staff/students/#{student.id}/learning_memory_audit",
          params: { evidence_type: ev_type, evidence_id: ev_id },
          headers: auth_headers(fixture[:tutor_a_token])
        assert_response :ok, "Expected 200 for evidence_type=#{ev_type}"
        assert_equal ev_type, json_body.dig("filters", "evidence_type")
        assert_equal ev_id, json_body.dig("filters", "evidence_id")
        matched_ids = json_body.dig(*target_path).map { |row| row["id"] }
        assert_equal [ ev_id ], matched_ids, "Expected exact filtered match for evidence_type=#{ev_type}"
      end

      get "/api/v1/staff/students/#{student.id}/learning_memory_audit",
        params: { evidence_type: "unknown_type" },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :unprocessable_entity
      assert_equal "invalid_evidence_type", json_body["code"]

      # 3) Next weekly scheduled refresh incorporates L1 feedback into outbound AI prompt and updates ai_version 1 -> 2
      AiGateway.adapter.calls.clear
      Memory::WeeklyProfileRefreshJob.perform_now(reference_date: today.iso8601)
      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 2, json_body.dig("ai_zone", "ai_version")
      assert_includes json_body.dig("ai_zone", "incorporated_feedback_ids"), fb_id
      incorporated_obs = json_body.dig("ai_zone", "observations").find { |o| o["key"] == first_obs["key"] }
      assert_equal true, incorporated_obs["corrected"]
      assert_equal "incorporated", incorporated_obs["feedback_status"]
      profile_call = AiGateway.adapter.calls.find do |c|
        c.dig(:payload, :task) == :student_tutoring_profile && c.dig(:payload, :context, :student_nickname) == "轩轩"
      end
      assert_not_nil profile_call
      assert_includes profile_call.dig(:payload, :prompt).to_s, correction_text
      v2_headline = json_body.dig("ai_zone", "headline")

      # 4) 15s Timeout -> logs & skips WITHOUT overwriting existing ai_summary or touching manual_notes
      AiGateway.adapter.simulate_timeout!(:compose_educational_content)
      timeout_result = Memory::WeeklyProfileRefreshJob.perform_now(reference_date: today.iso8601)
      assert timeout_result[:skipped_error_count] >= 1
      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 2, json_body.dig("ai_zone", "ai_version")
      assert_equal v2_headline, json_body.dig("ai_zone", "headline")
      assert_equal manual_directive, json_body.dig("manual_zone", "manual_notes")
      assert_equal 1, json_body.dig("manual_zone", "lock_version")

      # 5) Invalid AI output -> skips WITHOUT overwriting existing ai_summary
      AiGateway.adapter.reset_simulations!
      AiGateway.adapter.stub_response(:compose_educational_content, {
        content: "{}",
        data: { headline: "", observations: [] },
        model: "fake/broken"
      })
      Memory::WeeklyProfileRefreshJob.perform_now(reference_date: today.iso8601)
      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 2, json_body.dig("ai_zone", "ai_version")
      assert_equal v2_headline, json_body.dig("ai_zone", "headline")

      # 6) Malicious AI payload trying to inject manual_notes & hallucinated foreign snapshot IDs
      AiGateway.adapter.reset_simulations!
      AiGateway.adapter.stub_response(:compose_educational_content, {
        content: "{}",
        data: {
          manual_notes: "AI恶意覆盖人工备注",
          manual_lock_version: 999,
          headline: "综合观察已结合最新纠偏更新",
          learning_rhythm: "计算速度稳步提升，需强化抄写核对",
          care_tips: "做完竖式后逐位回核横式答案",
          observations: [
            {
              key: first_obs["key"],
              category: "feedback_adjustment",
              title: "已纳入老师纠偏：重点核对横式回抄",
              detail: "竖式对齐已有进步，后续练习聚焦结果抄写核对。",
              evidence_snapshot_ids: [ real_snap_id, 999_999 ],
              evidence_event_ids: [ review_event_id, 888_888 ],
              evidence_feedback_ids: [ fb_id, 777_777 ]
            }
          ]
        },
        model: "fake/malicious"
      })
      Memory::WeeklyProfileRefreshJob.perform_now(reference_date: today.iso8601)
      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 3, json_body.dig("ai_zone", "ai_version")
      assert_equal manual_directive, json_body.dig("manual_zone", "manual_notes")
      assert_equal 1, json_body.dig("manual_zone", "lock_version")
      refute_includes json_body.dig("ai_zone").to_json, "AI恶意覆盖人工备注"
      refute_includes json_body.dig("ai_zone", "observations", 0, "evidence_snapshot_ids"), 999_999
      assert_includes json_body.dig("ai_zone", "observations", 0, "evidence_snapshot_ids"), real_snap_id
      refute_includes json_body.dig("ai_zone", "observations", 0, "evidence_event_ids"), 888_888
      assert_includes json_body.dig("ai_zone", "observations", 0, "evidence_event_ids"), review_event_id
    end
  end

  test "unified prompt assembler injects manual notes ahead of AI summary across DailyReport, GrowthReport, PracticeSheet, and ProfileSynthesizer with zero minor PII leakage" do
    today = Date.new(2026, 12, 16)
    travel_to today.in_time_zone.change(hour: 18, min: 30) do
      fixture = setup_memory_fixture(today: today)
      student = fixture[:stu_a1]

      # Populate manual notes intentionally containing sensitive minor PII + concrete tutoring directive
      pii_manual_notes = "陈明轩在第一实验小学3年级2班上学，家长电话13912345678，在阳光实验总校晚托时优先先肯定草稿书写工整再温和提醒验算。"
      patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
        params: { manual_notes: pii_manual_notes, expected_lock_version: 0 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      m1 = create_mistake!(
        student: student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "两位数乘两位数" ],
        question_summary: "陈明轩在第一实验小学3年级2班测验中 45 × 27 算错进位，联系13987654321",
        cause_diagnosis: "阳光实验总校复盘发现进位小数字未标注",
        recorded_date: today
      )

      # Populate L3 AI summary via scheduled weekly job
      Memory::WeeklyProfileRefreshJob.perform_now(reference_date: today.iso8601)
      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 1, json_body.dig("ai_zone", "ai_version")

      # Clear captured calls and trigger all 4 outbound AI workflows
      AiGateway.adapter.calls.clear

      post "/api/v1/staff/students/#{student.id}/daily_report/generate",
        params: {
          report_date: today.iso8601,
          tutor_notes: "陈明轩今天从第一实验小学3年级2班放学后在阳光实验总校完成计算，妈妈电话13912345678已同步"
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      post "/api/v1/staff/students/#{student.id}/growth_reports",
        params: { period_type: "weekly", reference_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created

      post "/api/v1/staff/students/#{student.id}/practice_sheets",
        params: { mistake_ids: [ m1 ], question_count: 5, practice_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created

      Memory::WeeklyProfileRefreshJob.perform_now(reference_date: today.iso8601)

      compose_calls = AiGateway.adapter.calls.select { |c| c[:method] == :compose_educational_content }
      tasks_seen = compose_calls.map { |c| c.dig(:payload, :task) }
      assert_includes tasks_seen, :daily_report
      assert_includes tasks_seen, :growth_report
      assert_includes tasks_seen, :practice_sheet_variants
      assert_includes tasks_seen, :student_tutoring_profile

      # Hard PII zero-leakage invariant across EVERY outbound AiGateway call (prompt + system_prompt + context)
      forbidden_pii = [
        student.full_name,              # 陈明轩
        fixture[:class_a].school_name,  # 第一实验小学
        fixture[:class_a].full_name,    # 第一实验小学3年级2班
        "3年级2班",
        "三年级2班",
        fixture[:mom].phone_number,     # 13912345678
        fixture[:dad].phone_number,     # 13987654321
        fixture[:campus_a].name         # 阳光实验总校
      ]

      compose_calls.each do |call|
        task = call.dig(:payload, :task)
        serialized = JSON.generate(call[:payload])
        forbidden_pii.each do |secret|
          refute_includes serialized, secret, "Outbound AiGateway #{task} leaked PII: #{secret}"
        end
        refute_match(/(?<!\d)1[3-9]\d{9}(?!\d)/, serialized, "Outbound AiGateway #{task} leaked raw 11-digit phone number")
      end

      # Priority ordering invariant: Manual Notes zone MUST appear strictly BEFORE AI Auto zone
      %i[daily_report growth_report practice_sheet_variants].each do |task_name|
        call = compose_calls.find { |c| c.dig(:payload, :task) == task_name }
        prompt_text = call.dig(:payload, :prompt).to_s
        assert_includes prompt_text, "优先先肯定草稿书写工整再温和提醒验算", "#{task_name} prompt missing manual notes directive"
        manual_idx = prompt_text.index("老师人工固定备注区")
        ai_idx = prompt_text.index("AI 自动综合区")
        assert_not_nil manual_idx, "#{task_name} prompt missing 老师人工固定备注区 section"
        assert_not_nil ai_idx, "#{task_name} prompt missing AI 自动综合区 section"
        assert manual_idx < ai_idx, "#{task_name} prompt must place 老师人工固定备注区 strictly before AI 自动综合区"
      end
    end
  end

  test "zero full_name PII leakage in outbound AiGateway calls even when student.full_name equals student.nickname and appears in knowledge tags" do
    today = Date.new(2026, 12, 16)
    travel_to today.in_time_zone.change(hour: 18, min: 45) do
      fixture = setup_memory_fixture(today: today)
      same_name_student = Student.create!(
        campus: fixture[:campus_a],
        school_class: fixture[:class_a],
        care_group: fixture[:group_a],
        full_name: "林小溪",
        nickname: "林小溪",
        grade: 3,
        care_expires_on: today + 60.days
      )

      patch "/api/v1/staff/students/#{same_name_student.id}/tutoring_profile/manual_notes",
        params: {
          manual_notes: "林小溪在第一实验小学3年级2班，草稿习惯需要多鼓励。",
          expected_lock_version: 0
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      # Intentionally embed full_name inside knowledge_tags so both knowledge_code and knowledge_label contain it
      m_same = create_mistake!(
        student: same_name_student,
        token: fixture[:tutor_a_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "林小溪易错竖式进位" ],
        question_summary: "林小溪 39 × 24 漏加进位",
        cause_diagnosis: "林小溪未标记进位小数字",
        recorded_date: today
      )

      StudentHomeworkTask.create!(
        campus: fixture[:campus_a],
        student: same_name_student,
        homework_date: today,
        task_kind: StudentHomeworkTask::KIND_CUSTOM,
        subject: "数学",
        title: "林小溪专项计算加练",
        estimated_minutes: 15,
        duration_minutes: 15,
        status: StudentHomeworkTask::STATUS_COMPLETED,
        position: 1,
        created_by_user: fixture[:tutor_a],
        updated_by_user: fixture[:tutor_a]
      )

      AiGateway.adapter.calls.clear

      post "/api/v1/staff/students/#{same_name_student.id}/daily_report/generate",
        params: {
          report_date: today.iso8601,
          tutor_notes: "林小溪今日主动订正竖式计算"
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      post "/api/v1/staff/students/#{same_name_student.id}/growth_reports",
        params: { period_type: "weekly", reference_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created

      post "/api/v1/staff/students/#{same_name_student.id}/practice_sheets",
        params: { mistake_ids: [ m_same ], question_count: 5, practice_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created

      Memory::WeeklyProfileRefreshJob.perform_now(reference_date: today.iso8601)

      same_student_calls = AiGateway.adapter.calls.select do |c|
        c[:method] == :compose_educational_content &&
          c.dig(:payload, :context, :student_nickname) == "该学员"
      end
      assert_equal %i[daily_report growth_report practice_sheet_variants socratic_guide_card student_tutoring_profile].sort,
        same_student_calls.map { |c| c.dig(:payload, :task) }.uniq.sort

      AiGateway.adapter.calls.each do |call|
        serialized = JSON.generate(call[:payload])
        refute_includes serialized, "林小溪",
          "Outbound AiGateway #{call.dig(:payload, :task)} leaked legal full_name when full_name == nickname!"
      end
    end
  end

  private

  def setup_memory_fixture(today: Date.current)
    campus_a = Campus.create!(name: "阳光实验总校", address: "学府路88号", contact_phone: "010-88881111")
    campus_b = Campus.create!(name: "星河分校", address: "科苑路66号", contact_phone: "010-88882222")

    class_a = SchoolClass.create!(campus: campus_a, school_name: "第一实验小学", grade: 3, class_number: 2)
    class_b = SchoolClass.create!(campus: campus_b, school_name: "星河小学", grade: 4, class_number: 1)

    group_a = CareGroup.create!(campus: campus_a, name: "阳光三年级晚托组")
    group_b = CareGroup.create!(campus: campus_b, name: "星河四年级晚托组")

    manager = User.create!(phone_number: "13800130001", display_name: "王店长", wechat_openid: "openid_mgr_mem")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    tutor_a = User.create!(phone_number: "13800130002", display_name: "李辅导老师", wechat_openid: "openid_tutor_a_mem")
    tutor_a.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(
      user: tutor_a,
      campus: campus_a,
      care_group: group_a,
      tutor_name: "李辅导老师",
      phone_number: tutor_a.phone_number,
      active: true
    )
    group_a.update!(lead_tutor_user: tutor_a)

    tutor_b = User.create!(phone_number: "13800130003", display_name: "张分校老师", wechat_openid: "openid_tutor_b_mem")
    tutor_b.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(
      user: tutor_b,
      campus: campus_b,
      care_group: group_b,
      tutor_name: "张分校老师",
      phone_number: tutor_b.phone_number,
      active: true
    )
    group_b.update!(lead_tutor_user: tutor_b)

    stu_a1 = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "陈明轩",
      nickname: "轩轩",
      grade: 3,
      care_expires_on: today + 60.days
    )
    stu_expired = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "赵思涵",
      nickname: "涵涵",
      grade: 3,
      care_expires_on: today - 2.days
    )
    stu_b1 = Student.create!(
      campus: campus_b,
      school_class: class_b,
      care_group: group_b,
      full_name: "周宇航",
      nickname: "航航",
      grade: 4,
      care_expires_on: today + 45.days
    )

    mom = User.create!(phone_number: "13912345678", display_name: "陈妈妈", wechat_openid: "openid_mom_mem")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(
      student: stu_a1,
      user: mom,
      relation_label: "妈妈",
      is_primary: true
    )

    dad = User.create!(phone_number: "13987654321", display_name: "陈爸爸", wechat_openid: "openid_dad_mem")
    dad.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(
      student: stu_a1,
      user: dad,
      relation_label: "爸爸",
      is_primary: false
    )

    {
      campus_a: campus_a,
      campus_b: campus_b,
      class_a: class_a,
      group_a: group_a,
      manager: manager,
      tutor_a: tutor_a,
      tutor_b: tutor_b,
      mom: mom,
      dad: dad,
      stu_a1: stu_a1,
      stu_expired: stu_expired,
      stu_b1: stu_b1,
      manager_token: login_as_phone(manager.phone_number),
      tutor_a_token: login_as_phone(tutor_a.phone_number),
      tutor_b_token: login_as_phone(tutor_b.phone_number),
      mom_token: login_as_phone(mom.phone_number),
      dad_token: login_as_phone(dad.phone_number),
      guest_token: login_as_phone("13700009999")
    }
  end

  def create_mistake!(student:, token:, subject:, knowledge_tags:, question_summary:, cause_diagnosis:, recorded_date:)
    post "/api/v1/staff/students/#{student.id}/mistakes",
      params: {
        subject: subject,
        knowledge_tags: knowledge_tags,
        question_summary: question_summary,
        cause_diagnosis: cause_diagnosis,
        recorded_date: recorded_date.iso8601
      },
      headers: auth_headers(token),
      as: :json
    assert_response :created
    json_body.dig("mistake", "id")
  end
end
