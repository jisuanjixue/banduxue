require "test_helper"

class ReverseTickSettlementAndL1AuditTest < ActionDispatch::IntegrationTest
  test "reverse-tick batch settlement advances unflagged mistakes across 3/7/21-day stages to mastered, resets flagged mistakes from any stage to pending_correction, and persists immutable L1 review events" do
    day0 = Date.new(2026, 12, 1)
    fixture = nil
    m_all_pass_id = nil
    m_fail_at_s1_id = nil
    m_fail_at_s2_id = nil
    m_pending_in_sheet_id = nil
    sheet_1_id = nil
    sheet_2_id = nil
    sheet_3_id = nil

    # Day 0: create 4 mistakes for stu_a1: 3 corrected_on_site (stage 1, due Day 3) + 1 pending_correction (stage 0)
    travel_to day0.in_time_zone.change(hour: 18, min: 0) do
      fixture = setup_settlement_fixture(today: day0)
      student = fixture[:stu_a1]

      m_all_pass_id = create_and_correct_mistake!(
        student: student, token: fixture[:tutor_a_token],
        subject: "数学", summary: "竖式连续进位乘法（全程通过通关）", date: day0
      )
      m_fail_at_s1_id = create_and_correct_mistake!(
        student: student, token: fixture[:tutor_a_token],
        subject: "数学", summary: "靠墙围篱笆周长变式（第1档仍错）", date: day0
      )
      m_fail_at_s2_id = create_and_correct_mistake!(
        student: student, token: fixture[:tutor_a_token],
        subject: "语文", summary: "古诗易错字默写（第2档仍错）", date: day0
      )
      m_pending_in_sheet_id = create_pending_mistake!(
        student: student, token: fixture[:tutor_a_token],
        subject: "英语", summary: "一般现在时单三漏加 s（待订正入卷）", date: day0
      )
    end

    # Day 3: generate PracticeSheet #1 containing all 4 mistakes and settle with reverse-tick [m_fail_at_s1_id]
    day3 = day0 + 3.days
    travel_to day3.in_time_zone.change(hour: 19, min: 0) do
      sheet_1_id = create_practice_sheet!(
        student: fixture[:stu_a1],
        token: fixture[:tutor_a_token],
        mistake_ids: [ m_all_pass_id, m_fail_at_s1_id, m_fail_at_s2_id, m_pending_in_sheet_id ],
        practice_date: day3
      )

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_1_id}/settle_reviews",
        params: {
          failed_mistake_ids: [ m_fail_at_s1_id ],
          idempotency_key: "sheet1-settle-day3"
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      assert_equal false, json_body["idempotent_replay"]
      summary = json_body["summary"]
      assert_equal 4, summary["total_count"]
      assert_equal 3, summary["passed_count"]
      assert_equal 1, summary["advanced_to_day_3_count"]
      assert_equal 2, summary["advanced_to_day_7_count"]
      assert_equal 0, summary["advanced_to_day_21_count"]
      assert_equal 0, summary["mastered_count"]
      assert_equal 1, summary["failed_count"]
      assert_equal 0, summary["skipped_mastered_count"]

      batch = json_body["batch"]
      assert_not_nil batch["id"]
      assert_equal "sheet1-settle-day3", batch["idempotency_key"]
      assert_equal sheet_1_id, batch["practice_sheet_id"]
      assert_equal "李老师", batch["operator_name"]
      assert_equal 4, batch["total_count"]
      assert_equal 3, batch["passed_count"]
      assert_equal 1, batch["failed_count"]
      assert_equal 0, batch["mastered_count"]

      by_id = json_body["updated_mistakes"].index_by { |m| m["id"] }
      # Stage 1 -> Stage 2 (+7d)
      assert_equal "corrected_on_site", by_id.dig(m_all_pass_id, "status")
      assert_equal 2, by_id.dig(m_all_pass_id, "review_stage")
      assert_equal "复测通过 · 进 21 天档", by_id.dig(m_all_pass_id, "next_pass_stage_label")
      assert_equal (day3 + 7.days).iso8601, by_id.dig(m_all_pass_id, "next_review_on")
      assert_equal 1, by_id.dig(m_all_pass_id, "mastery_evidence_count")
      assert_equal 0, by_id.dig(m_all_pass_id, "review_retry_count")
      assert by_id.dig(m_all_pass_id, "last_reviewed_at").present?

      # Stage 0 (pending_correction) passed -> Stage 1 (+3d) & corrected_on_site
      assert_equal "corrected_on_site", by_id.dig(m_pending_in_sheet_id, "status")
      assert_equal 1, by_id.dig(m_pending_in_sheet_id, "review_stage")
      assert_equal "复测通过 · 进 7 天档", by_id.dig(m_pending_in_sheet_id, "next_pass_stage_label")
      assert_equal (day3 + 3.days).iso8601, by_id.dig(m_pending_in_sheet_id, "next_review_on")
      assert_equal 1, by_id.dig(m_pending_in_sheet_id, "mastery_evidence_count")

      # Stage 1 failed -> pending_correction, stage 0, next_review_on=nil, retry_count=1
      assert_equal "pending_correction", by_id.dig(m_fail_at_s1_id, "status")
      assert_equal 0, by_id.dig(m_fail_at_s1_id, "review_stage")
      assert_nil by_id.dig(m_fail_at_s1_id, "next_review_on")
      assert_equal 1, by_id.dig(m_fail_at_s1_id, "review_retry_count")
      assert_equal 0, by_id.dig(m_fail_at_s1_id, "mastery_evidence_count")
      assert by_id.dig(m_fail_at_s1_id, "last_reviewed_at").present?

      # Verify 4 L1 immutable review events appended with exact stage transitions and source="practice_sheet"
      events = json_body["events"]
      assert_equal 4, events.size
      event_by_mistake = events.index_by { |e| e["mistake_record_id"] }
      assert_equal "passed", event_by_mistake.dig(m_all_pass_id, "outcome")
      assert_equal "practice_sheet", event_by_mistake.dig(m_all_pass_id, "source")
      assert_equal 1, event_by_mistake.dig(m_all_pass_id, "stage_before")
      assert_equal 2, event_by_mistake.dig(m_all_pass_id, "stage_after")
      assert_equal "failed", event_by_mistake.dig(m_fail_at_s1_id, "outcome")
      assert_equal 1, event_by_mistake.dig(m_fail_at_s1_id, "stage_before")
      assert_equal 0, event_by_mistake.dig(m_fail_at_s1_id, "stage_after")
      assert_equal "pending_correction", event_by_mistake.dig(m_fail_at_s1_id, "status_after")

      # Strict L1 immutability check: persisted MistakeReviewEvent and MistakeReviewBatch reject UPDATE and DELETE
      persisted_event = MistakeReviewEvent.find(event_by_mistake.dig(m_all_pass_id, "id"))
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_event.update!(outcome: "failed") }
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_event.destroy! }
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_event.delete }
      assert_raises(ActiveRecord::ReadOnlyRecord) { MistakeReviewEvent.update_all(outcome: "failed") }
      assert_raises(ActiveRecord::ReadOnlyRecord) { MistakeReviewEvent.delete_all }
      assert_raises(ActiveRecord::ReadOnlyRecord) { MistakeReviewEvent.where(id: persisted_event.id).update_all(outcome: "failed") }
      assert_raises(ActiveRecord::ReadOnlyRecord) { MistakeReviewEvent.where(id: persisted_event.id).delete_all }

      persisted_batch = MistakeReviewBatch.find(batch["id"])
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_batch.update!(passed_count: 99) }
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_batch.destroy! }
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_batch.delete }
      assert_raises(ActiveRecord::ReadOnlyRecord) { MistakeReviewBatch.update_all(passed_count: 99) }
      assert_raises(ActiveRecord::ReadOnlyRecord) { MistakeReviewBatch.delete_all }
      assert_raises(ActiveRecord::ReadOnlyRecord) { MistakeReviewBatch.where(id: persisted_batch.id).update_all(passed_count: 99) }
      assert_raises(ActiveRecord::ReadOnlyRecord) { MistakeReviewBatch.where(id: persisted_batch.id).delete_all }

      # PracticeSheet detail reflects latest_review_batch audit metadata
      get "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_1_id}",
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal batch["id"], json_body.dig("practice_sheet", "latest_review_batch", "id")
      assert_equal 3, json_body.dig("practice_sheet", "latest_review_batch", "passed_count")
      assert_equal 1, json_body.dig("practice_sheet", "latest_review_batch", "failed_count")
    end

    # Day 10 (+7 days from Day 3): settle PracticeSheet #2 with m_all_pass_id passing (stage 2 -> 3, +21d)
    # and m_fail_at_s2_id failing from stage 2 -> pending_correction stage 0
    day10 = day3 + 7.days
    travel_to day10.in_time_zone.change(hour: 19, min: 0) do
      sheet_2_id = create_practice_sheet!(
        student: fixture[:stu_a1],
        token: fixture[:tutor_a_token],
        mistake_ids: [ m_all_pass_id, m_fail_at_s2_id ],
        practice_date: day10
      )

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_2_id}/settle_reviews",
        params: {
          failed_mistake_ids: [ m_fail_at_s2_id ],
          idempotency_key: "sheet2-settle-day10"
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      assert_equal 2, json_body.dig("summary", "total_count")
      assert_equal 1, json_body.dig("summary", "passed_count")
      assert_equal 0, json_body.dig("summary", "advanced_to_day_7_count")
      assert_equal 1, json_body.dig("summary", "advanced_to_day_21_count")
      assert_equal 0, json_body.dig("summary", "mastered_count")
      assert_equal 1, json_body.dig("summary", "failed_count")

      by_id = json_body["updated_mistakes"].index_by { |m| m["id"] }
      assert_equal "corrected_on_site", by_id.dig(m_all_pass_id, "status")
      assert_equal 3, by_id.dig(m_all_pass_id, "review_stage")
      assert_equal (day10 + 21.days).iso8601, by_id.dig(m_all_pass_id, "next_review_on")
      assert_equal 2, by_id.dig(m_all_pass_id, "mastery_evidence_count")

      assert_equal "pending_correction", by_id.dig(m_fail_at_s2_id, "status")
      assert_equal 0, by_id.dig(m_fail_at_s2_id, "review_stage")
      assert_nil by_id.dig(m_fail_at_s2_id, "next_review_on")
      assert_equal 1, by_id.dig(m_fail_at_s2_id, "review_retry_count")
      assert_equal 1, by_id.dig(m_fail_at_s2_id, "mastery_evidence_count")
    end

    # Day 31 (+21 days from Day 10): re-authenticate past 30-day session TTL and settle PracticeSheet #3
    # with empty failed_mistake_ids: [] (all passed!). m_all_pass_id advances stage 3 -> stage 4 mastered.
    day31 = day10 + 21.days
    travel_to day31.in_time_zone.change(hour: 19, min: 0) do
      fresh_tutor_token = login_as_phone("13800009611")
      fresh_mom_token = login_as_phone("13800009621")

      sheet_3_id = create_practice_sheet!(
        student: fixture[:stu_a1],
        token: fresh_tutor_token,
        mistake_ids: [ m_all_pass_id ],
        practice_date: day31
      )

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_3_id}/settle_reviews",
        params: {
          failed_mistake_ids: [],
          idempotency_key: "sheet3-settle-day31"
        },
        headers: auth_headers(fresh_tutor_token),
        as: :json
      assert_response :ok

      assert_equal 1, json_body.dig("summary", "total_count")
      assert_equal 1, json_body.dig("summary", "passed_count")
      assert_equal 1, json_body.dig("summary", "mastered_count")
      assert_equal 0, json_body.dig("summary", "failed_count")
      assert_equal true, json_body.dig("practice_sheet", "all_source_mistakes_mastered")
      assert json_body.dig("practice_sheet", "mastered_at").present?

      mastered_item = json_body["updated_mistakes"].first
      assert_equal "mastered", mastered_item["status"]
      assert_equal 4, mastered_item["review_stage"]
      assert_nil mastered_item["next_review_on"]
      assert_equal 3, mastered_item["mastery_evidence_count"]
      assert_equal "mastered", mastered_item["review_state"]

      # Verify follow-up staff review queue no longer includes mastered item
      get "/api/v1/staff/review_queue",
        params: { student_id: fixture[:stu_a1].id },
        headers: auth_headers(fresh_tutor_token)
      assert_response :ok
      assert_not_includes json_body["items"].map { |i| i["id"] }, m_all_pass_id

      # Verify follow-up parent gentle progress view shows positive progress with zero internal leakage
      get "/api/v1/parent/students/#{fixture[:stu_a1].id}/mistakes",
        headers: auth_headers(fresh_mom_token)
      assert_response :ok
      parent_by_id = json_body["mistakes"].index_by { |m| m["id"] }
      assert_equal "mastered", parent_by_id.dig(m_all_pass_id, "status")
      assert_equal "巩固已通关", parent_by_id.dig(m_all_pass_id, "review_progress_label")
      assert_equal 3, parent_by_id.dig(m_all_pass_id, "mastery_evidence_count")
      assert_not parent_by_id[m_all_pass_id].key?("review_retry_count")
      assert_not parent_by_id[m_all_pass_id].key?("next_review_on")
      assert_not parent_by_id[m_all_pass_id].key?("review_stage")
      assert_not parent_by_id[m_all_pass_id].key?("next_pass_stage_label")
    end
  end

  test "batch settlement rejects illegal mistake IDs with full atomic rollback, handles idempotent replay and key conflicts cleanly, supports optional mistake_ids subset, and enforces auth and in-care guards" do
    day0 = Date.new(2026, 12, 1)
    fixture = nil
    m_in_sheet_1 = nil
    m_in_sheet_2 = nil
    m_unlinked_same_student = nil
    m_other_student = nil
    sheet_1_id = nil
    sheet_2_id = nil
    failed_sheet_id = nil

    travel_to day0.in_time_zone.change(hour: 18, min: 0) do
      fixture = setup_settlement_fixture(today: day0)
      m_in_sheet_1 = create_and_correct_mistake!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        subject: "数学", summary: "卷内错题 A", date: day0
      )
      m_in_sheet_2 = create_and_correct_mistake!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        subject: "语文", summary: "卷内错题 B", date: day0
      )
      m_unlinked_same_student = create_and_correct_mistake!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        subject: "英语", summary: "同生未入卷错题 C", date: day0
      )
      m_other_student = create_and_correct_mistake!(
        student: fixture[:stu_a2], token: fixture[:tutor_a_token],
        subject: "数学", summary: "其他学员错题 D", date: day0
      )
    end

    day3 = day0 + 3.days
    travel_to day3.in_time_zone.change(hour: 19, min: 0) do
      sheet_1_id = create_practice_sheet!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        mistake_ids: [ m_in_sheet_1, m_in_sheet_2 ], practice_date: day3
      )
      sheet_2_id = create_practice_sheet!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        mistake_ids: [ m_unlinked_same_student ], practice_date: day3
      )

      # Create a failed (non-ready) PracticeSheet to verify sheet_not_ready guard
      AiGateway.adapter.simulate_timeout!(:compose_educational_content)
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets",
        params: { mistake_ids: [ m_in_sheet_1 ], question_count: 5, practice_date: day3.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      failed_sheet_id = json_body.dig("practice_sheet", "id")
      assert_equal "failed", json_body.dig("practice_sheet", "status")
      AiGateway.adapter.reset_simulations!

      # 1) Non-ready sheet -> 422 sheet_not_ready
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{failed_sheet_id}/settle_reviews",
        params: { failed_mistake_ids: [], idempotency_key: "key-failed-sheet" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "sheet_not_ready", json_body["code"]

      # 2) Missing/blank idempotency_key -> 422 invalid_idempotency_key
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_1_id}/settle_reviews",
        params: { failed_mistake_ids: [], idempotency_key: "   " },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "invalid_idempotency_key", json_body["code"]

      # 3) Illegal mistake IDs (same student unlinked, another student, non-existent, bad subset) -> 422 + ZERO DB writes
      illegal_payloads = [
        { failed_mistake_ids: [ m_in_sheet_1, m_unlinked_same_student ], idempotency_key: "illegal-unlinked" },
        { failed_mistake_ids: [ m_other_student ], idempotency_key: "illegal-other-student" },
        { failed_mistake_ids: [ 999_999_999 ], idempotency_key: "illegal-nonexistent" },
        { failed_mistake_ids: [ -3 ], idempotency_key: "illegal-negative" },
        { mistake_ids: [ m_in_sheet_1, m_unlinked_same_student ], failed_mistake_ids: [], idempotency_key: "illegal-subset" },
        { mistake_ids: [], failed_mistake_ids: [], idempotency_key: "illegal-empty-subset" },
        { mistake_ids: [ m_in_sheet_1 ], failed_mistake_ids: [ m_in_sheet_2 ], idempotency_key: "illegal-failed-outside-subset" }
      ]

      illegal_payloads.each do |payload|
        assert_no_difference [ "MistakeReviewBatch.count", "MistakeReviewEvent.count" ] do
          post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_1_id}/settle_reviews",
            params: payload,
            headers: auth_headers(fixture[:tutor_a_token]),
            as: :json
          assert_response :unprocessable_entity, "Expected 422 for payload #{payload.inspect}"
          assert_equal "invalid_mistake_selection", json_body["code"]
        end
      end

      # Confirm ZERO partial writes occurred on m_in_sheet_1 and m_in_sheet_2
      assert_equal 1, MistakeRecord.find(m_in_sheet_1).review_stage
      assert_equal 0, MistakeRecord.find(m_in_sheet_1).mastery_evidence_count
      assert_equal 0, MistakeRecord.find(m_in_sheet_1).review_retry_count
      assert_equal 1, MistakeRecord.find(m_in_sheet_2).review_stage

      # 4) Valid settlement with empty failed_mistake_ids: [] advances both m_in_sheet_1 & m_in_sheet_2 to stage 2 (+7d)
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_1_id}/settle_reviews",
        params: { failed_mistake_ids: [], idempotency_key: "idem-sheet1-v1" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      first_response = json_body.dup
      assert_equal false, first_response["idempotent_replay"]
      assert_equal 2, first_response.dig("summary", "passed_count")
      assert_equal 2, first_response.dig("summary", "advanced_to_day_7_count")
      assert_equal 1, MistakeReviewBatch.count
      assert_equal 2, MistakeReviewEvent.count

      # 5) Repeating with the exact same (student_id, idempotency_key) returns idempotent_replay: true,
      # identical batch & summary, and does NOT advance stages again or append duplicate rows!
      assert_no_difference [ "MistakeReviewBatch.count", "MistakeReviewEvent.count" ] do
        post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_1_id}/settle_reviews",
          params: { failed_mistake_ids: [], idempotency_key: "idem-sheet1-v1" },
          headers: auth_headers(fixture[:tutor_a_token]),
          as: :json
        assert_response :ok
      end
      assert_equal true, json_body["idempotent_replay"]
      assert_equal first_response["batch"], json_body["batch"]
      assert_equal first_response["summary"], json_body["summary"]
      assert_equal 2, MistakeRecord.find(m_in_sheet_1).review_stage
      assert_equal 1, MistakeRecord.find(m_in_sheet_1).mastery_evidence_count

      # 6) Reusing the same idempotency_key on a DIFFERENT PracticeSheet for the same student -> 409 conflict
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_2_id}/settle_reviews",
        params: { failed_mistake_ids: [], idempotency_key: "idem-sheet1-v1" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :conflict
      assert_equal "idempotency_key_conflict", json_body["code"]

      # 6b) Re-settling an ALREADY-settled PracticeSheet under a DIFFERENT idempotency_key -> 409 practice_sheet_already_settled
      assert_no_difference [ "MistakeReviewBatch.count", "MistakeReviewEvent.count" ] do
        post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_1_id}/settle_reviews",
          params: { failed_mistake_ids: [], idempotency_key: "idem-sheet1-different-key" },
          headers: auth_headers(fixture[:tutor_a_token]),
          as: :json
        assert_response :conflict
        assert_equal "practice_sheet_already_settled", json_body["code"]
      end

      # 7) Optional mistake_ids subset settles ONLY the specified in-sheet mistake on a fresh unsettled sheet
      sheet_subset_id = create_practice_sheet!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        mistake_ids: [ m_in_sheet_1, m_in_sheet_2 ], practice_date: day3
      )
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_subset_id}/settle_reviews",
        params: {
          mistake_ids: [ m_in_sheet_1 ],
          failed_mistake_ids: [],
          idempotency_key: "idem-sheet-subset-v1"
        },
        headers: auth_headers(fixture[:manager_token]),
        as: :json
      assert_response :ok
      assert_equal 1, json_body.dig("summary", "total_count")
      assert_equal 1, json_body.dig("summary", "advanced_to_day_21_count")
      assert_equal 3, MistakeRecord.find(m_in_sheet_1).review_stage
      assert_equal 2, MistakeRecord.find(m_in_sheet_2).review_stage

      # 7b) Already-mastered (stage 4) records on a sheet are NEVER mutated, demoted, or generate bogus 4 -> 4 L1 events
      sheet_mixed_id = create_practice_sheet!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        mistake_ids: [ m_in_sheet_1, m_in_sheet_2 ], practice_date: day3
      )
      # Advance m_in_sheet_1 from stage 3 -> stage 4 mastered BEFORE settling sheet_mixed_id
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{m_in_sheet_1}/review",
        params: { outcome: "passed", review_date: day3.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "mastered", MistakeRecord.find(m_in_sheet_1).status
      mastered_evidence_before = MistakeRecord.find(m_in_sheet_1).mastery_evidence_count

      # Even if caller passes the already-mastered mistake inside failed_mistake_ids, it is cleanly skipped (not demoted)
      assert_difference "MistakeReviewEvent.count", 1 do
        post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_mixed_id}/settle_reviews",
          params: {
            failed_mistake_ids: [ m_in_sheet_1 ],
            idempotency_key: "idem-mixed-skip-mastered"
          },
          headers: auth_headers(fixture[:tutor_a_token]),
          as: :json
        assert_response :ok
      end
      assert_equal 1, json_body.dig("summary", "total_count")
      assert_equal 1, json_body.dig("summary", "passed_count")
      assert_equal 0, json_body.dig("summary", "failed_count")
      assert_equal 0, json_body.dig("summary", "mastered_count")
      assert_equal 1, json_body.dig("summary", "skipped_mastered_count")
      assert_equal [ m_in_sheet_2 ], json_body["events"].map { |e| e["mistake_record_id"] }
      assert_equal "mastered", MistakeRecord.find(m_in_sheet_1).status
      assert_equal 4, MistakeRecord.find(m_in_sheet_1).review_stage
      assert_equal mastered_evidence_before, MistakeRecord.find(m_in_sheet_1).mastery_evidence_count
      assert_equal 0, MistakeRecord.find(m_in_sheet_1).review_retry_count

      # All-mastered sheet (all linked mistakes mastered before settlement) rejects with 422 no_settleable_mistakes
      sheet_all_mastered_id = create_practice_sheet!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        mistake_ids: [ m_in_sheet_2 ], practice_date: day3
      )
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{m_in_sheet_2}/review",
        params: { outcome: "passed", review_date: day3.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "mastered", MistakeRecord.find(m_in_sheet_2).status

      assert_no_difference [ "MistakeReviewBatch.count", "MistakeReviewEvent.count" ] do
        post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_all_mastered_id}/settle_reviews",
          params: { failed_mistake_ids: [], idempotency_key: "idem-all-mastered-reject" },
          headers: auth_headers(fixture[:tutor_a_token]),
          as: :json
        assert_response :unprocessable_entity
        assert_equal "no_settleable_mistakes", json_body["code"]
      end

      # 8) Auth & cross-campus isolation guards
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_2_id}/settle_reviews",
        params: { failed_mistake_ids: [], idempotency_key: "auth-unauth" },
        as: :json
      assert_response :unauthorized
      assert_equal "unauthenticated", json_body["code"]

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_2_id}/settle_reviews",
        params: { failed_mistake_ids: [], idempotency_key: "auth-tutor-b" },
        headers: auth_headers(fixture[:tutor_b_token]),
        as: :json
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_2_id}/settle_reviews",
        params: { failed_mistake_ids: [], idempotency_key: "auth-parent" },
        headers: auth_headers(fixture[:mom_token]),
        as: :json
      assert_response :forbidden
      assert_equal "forbidden_role", json_body["code"]

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_2_id}/settle_reviews",
        params: { failed_mistake_ids: [], idempotency_key: "auth-guest" },
        headers: auth_headers(fixture[:guest_token]),
        as: :json
      assert_response :forbidden
      assert_equal "guest_access_denied", json_body["code"]

      # 9) Expired student guards reject settlement with 422 student_not_in_care — EVEN WITH A BACKDATED review_date!
      fixture[:stu_a1].update!(care_expires_on: day3 - 1.day)
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_2_id}/settle_reviews",
        params: { failed_mistake_ids: [], idempotency_key: "expired-student-key" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      assert_no_difference [ "MistakeReviewBatch.count", "MistakeReviewEvent.count" ] do
        post "/api/v1/staff/students/#{fixture[:stu_a1].id}/practice_sheets/#{sheet_2_id}/settle_reviews",
          params: {
            failed_mistake_ids: [],
            idempotency_key: "expired-backdated-bypass-attempt",
            review_date: (day3 - 10.days).iso8601
          },
          headers: auth_headers(fixture[:tutor_a_token]),
          as: :json
        assert_response :unprocessable_entity
        assert_equal "student_not_in_care", json_body["code"]
      end
    end
  end

  test "single-mistake manual review follows the exact same 3/7/21-day state machine, appends immutable source=manual L1 events, and enforces validation and authorization guards" do
    day0 = Date.new(2026, 12, 1)
    fixture = nil
    mistake_pass_id = nil
    mistake_fail_id = nil

    travel_to day0.in_time_zone.change(hour: 18, min: 0) do
      fixture = setup_settlement_fixture(today: day0)
      mistake_pass_id = create_and_correct_mistake!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        subject: "数学", summary: "单题手动复测通关用例", date: day0
      )
      mistake_fail_id = create_and_correct_mistake!(
        student: fixture[:stu_a1], token: fixture[:tutor_a_token],
        subject: "语文", summary: "单题手动复测仍错用例", date: day0
      )
    end

    # Day 3: stage 1 -> stage 2 (+7d) via manual review passed
    day3 = day0 + 3.days
    travel_to day3.in_time_zone.change(hour: 19, min: 0) do
      # Invalid outcome rejected with 422
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_pass_id}/review",
        params: { outcome: "skipped" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "invalid_review_outcome", json_body["code"]

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_pass_id}/review",
        params: { outcome: "passed" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "corrected_on_site", json_body.dig("mistake", "status")
      assert_equal 2, json_body.dig("mistake", "review_stage")
      assert_equal (day3 + 7.days).iso8601, json_body.dig("mistake", "next_review_on")
      assert_equal 1, json_body.dig("mistake", "mastery_evidence_count")

      event = json_body["event"]
      assert_equal "manual", event["source"]
      assert_equal "passed", event["outcome"]
      assert_nil event["practice_sheet_id"]
      assert_nil event["mistake_review_batch_id"]
      assert_equal 1, event["stage_before"]
      assert_equal 2, event["stage_after"]
      assert_equal "李老师", event["operator_name"]

      persisted_event = MistakeReviewEvent.find(event["id"])
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_event.update!(outcome: "failed") }
      assert_raises(ActiveRecord::ReadOnlyRecord) { persisted_event.destroy! }

      # Advance mistake_fail_id to stage 2 then stage 3 before testing manual failure from stage 3!
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_fail_id}/review",
        params: { outcome: "passed" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal 2, json_body.dig("mistake", "review_stage")
    end

    # Day 10: stage 2 -> stage 3 (+21d) for both items
    day10 = day3 + 7.days
    travel_to day10.in_time_zone.change(hour: 19, min: 0) do
      [ mistake_pass_id, mistake_fail_id ].each do |mid|
        post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mid}/review",
          params: { outcome: "passed" },
          headers: auth_headers(fixture[:tutor_a_token]),
          as: :json
        assert_response :ok
        assert_equal 3, json_body.dig("mistake", "review_stage")
        assert_equal (day10 + 21.days).iso8601, json_body.dig("mistake", "next_review_on")
      end
    end

    # Day 31: stage 3 passed -> stage 4 mastered; stage 3 failed -> pending_correction stage 0 with retry_count=1
    day31 = day10 + 21.days
    travel_to day31.in_time_zone.change(hour: 19, min: 0) do
      fresh_tutor_a = login_as_phone("13800009611")
      fresh_tutor_b = login_as_phone("13800009612")
      fresh_mom = login_as_phone("13800009621")

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_pass_id}/review",
        params: { outcome: "passed" },
        headers: auth_headers(fresh_tutor_a),
        as: :json
      assert_response :ok
      assert_equal "mastered", json_body.dig("mistake", "status")
      assert_equal 4, json_body.dig("mistake", "review_stage")
      assert_nil json_body.dig("mistake", "next_review_on")
      assert_equal 3, json_body.dig("mistake", "mastery_evidence_count")
      assert_equal 3, json_body.dig("event", "stage_before")
      assert_equal 4, json_body.dig("event", "stage_after")

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_fail_id}/review",
        params: { outcome: "failed" },
        headers: auth_headers(fresh_tutor_a),
        as: :json
      assert_response :ok
      assert_equal "pending_correction", json_body.dig("mistake", "status")
      assert_equal 0, json_body.dig("mistake", "review_stage")
      assert_nil json_body.dig("mistake", "next_review_on")
      assert_equal 1, json_body.dig("mistake", "review_retry_count")
      assert_equal "failed", json_body.dig("event", "outcome")
      assert_equal 3, json_body.dig("event", "stage_before")
      assert_equal 0, json_body.dig("event", "stage_after")

      # Manual review strictly rejects stage 0 (pending_correction) and stage 4 (mastered) records
      assert_no_difference "MistakeReviewEvent.count" do
        post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_fail_id}/review",
          params: { outcome: "passed" },
          headers: auth_headers(fresh_tutor_a),
          as: :json
        assert_response :unprocessable_entity
        assert_equal "mistake_not_in_review_queue", json_body["code"]
      end

      %w[passed failed].each do |attempt_outcome|
        assert_no_difference "MistakeReviewEvent.count" do
          post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_pass_id}/review",
            params: { outcome: attempt_outcome },
            headers: auth_headers(fresh_tutor_a),
            as: :json
          assert_response :unprocessable_entity
          assert_equal "mistake_not_in_review_queue", json_body["code"]
        end
      end
      assert_equal "mastered", MistakeRecord.find(mistake_pass_id).status
      assert_equal 4, MistakeRecord.find(mistake_pass_id).review_stage
      assert_equal 3, MistakeRecord.find(mistake_pass_id).mastery_evidence_count

      # Cross-campus Tutor B, Parent, and expired student (including backdated review_date bypass attempt) guards
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_fail_id}/review",
        params: { outcome: "passed" },
        headers: auth_headers(fresh_tutor_b),
        as: :json
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_fail_id}/review",
        params: { outcome: "passed" },
        headers: auth_headers(fresh_mom),
        as: :json
      assert_response :forbidden
      assert_equal "forbidden_role", json_body["code"]

      fixture[:stu_a1].update!(care_expires_on: day31 - 1.day)
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_fail_id}/review",
        params: { outcome: "passed" },
        headers: auth_headers(fresh_tutor_a),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      # Backdated review_date cannot bypass real-time expiry check
      post "/api/v1/staff/students/#{fixture[:stu_a1].id}/mistakes/#{mistake_fail_id}/review",
        params: { outcome: "passed", review_date: (day31 - 10.days).iso8601 },
        headers: auth_headers(fresh_tutor_a),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]
    end
  end

  private

  def create_pending_mistake!(student:, token:, subject:, summary:, date:)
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
    json_body.dig("mistake", "id")
  end

  def create_and_correct_mistake!(student:, token:, subject:, summary:, date:)
    mistake_id = create_pending_mistake!(
      student: student, token: token, subject: subject, summary: summary, date: date
    )
    patch "/api/v1/staff/students/#{student.id}/mistakes/#{mistake_id}/status",
      params: { status: "corrected_on_site" },
      headers: auth_headers(token),
      as: :json
    assert_response :ok
    mistake_id
  end

  def create_practice_sheet!(student:, token:, mistake_ids:, practice_date:)
    post "/api/v1/staff/students/#{student.id}/practice_sheets",
      params: {
        mistake_ids: mistake_ids,
        question_count: 6,
        practice_date: practice_date.iso8601
      },
      headers: auth_headers(token),
      as: :json
    assert_response :created
    assert_equal "ready", json_body.dig("practice_sheet", "status")
    json_body.dig("practice_sheet", "id")
  end

  def setup_settlement_fixture(today: Date.current)
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800008800")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800008809")

    class_a3 = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    class_b3 = campus_b.school_classes.create!(school_name: "东城小学", grade: 3, class_number: 1)

    group_a1 = campus_a.care_groups.create!(name: "低年段晚托组", grade_band_description: "1-3年级")
    group_b1 = campus_b.care_groups.create!(name: "分校晚托组", grade_band_description: "1-6年级")

    manager = User.create!(phone_number: "13800009610", display_name: "王店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800009611", care_group: group_a1
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800009612", care_group: group_b1
    )

    stu_a1 = Student.create!(
      campus: campus_a, school_class: class_a3, care_group: group_a1,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: today + 90.days
    )
    stu_a2 = Student.create!(
      campus: campus_a, school_class: class_a3, care_group: group_a1,
      full_name: "周小芽", nickname: "小芽", grade: 3, care_expires_on: today + 90.days
    )
    stu_b1 = Student.create!(
      campus: campus_b, school_class: class_b3, care_group: group_b1,
      full_name: "吴天天", nickname: "天天", grade: 3, care_expires_on: today + 90.days
    )

    mom = User.create!(phone_number: "13800009621", display_name: "乐乐妈妈")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_a1, user: mom, relation_label: "妈妈", is_primary: true)

    {
      campus_a: campus_a,
      campus_b: campus_b,
      stu_a1: stu_a1,
      stu_a2: stu_a2,
      stu_b1: stu_b1,
      manager_token: login_as_phone("13800009610"),
      tutor_a_token: login_as_phone("13800009611"),
      tutor_b_token: login_as_phone("13800009612"),
      mom_token: login_as_phone("13800009621"),
      guest_token: login_as_phone("13800009699")
    }
  end
end
