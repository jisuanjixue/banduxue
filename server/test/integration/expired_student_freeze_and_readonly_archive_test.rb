require "test_helper"

class ExpiredStudentFreezeAndReadonlyArchiveTest < ActionDispatch::IntegrationTest
  test "expired student freezes L3 profile, skips scheduled sweeps with zero AI calls, rejects new review/guide writes, preserves parent & manager read-only archives, and unfreezes on renewal" do
    day_active = Date.new(2026, 12, 10)
    day_expired = Date.new(2026, 12, 17)
    fixture = nil
    student = nil
    active_peer = nil

    published_mistake_id = nil
    draft_mistake_id = nil
    sheet_id = nil
    manual_note_text = "线下观察：做题前先勾画关键字，需小步正向表扬。"

    # Phase 1: While student is still in care (`day_active`), build active review queue, PracticeSheet,
    # L2 snapshots, L3 dual-zone profile, 1 published guide card (via DailyReport confirm_send) & 1 draft guide card.
    travel_to day_active.in_time_zone.change(hour: 18, min: 30) do
      fixture = setup_expiry_fixture(expiry_date: day_active + 3.days)
      student = fixture[:stu_expiring]
      active_peer = fixture[:stu_active]
      # Mistake #1: extracted/logged on report day -> manual guide card -> bundled published with DailyReport
      post "/api/v1/staff/students/#{student.id}/mistakes",
        params: {
          subject: "数学",
          knowledge_tags: [ "4年级数学", "多位数乘一位数" ],
          question_summary: "125 × 8 误算为 900",
          cause_diagnosis: "连续进位漏加",
          recorded_date: day_active.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      published_mistake_id = json_body.dig("mistake", "id")

      patch "/api/v1/staff/students/#{student.id}/mistakes/#{published_mistake_id}/status",
        params: { status: "corrected_on_site" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      post "/api/v1/staff/students/#{student.id}/mistakes/#{published_mistake_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created

      post "/api/v1/staff/students/#{student.id}/daily_report/confirm_send",
        params: {
          report_date: day_active.iso8601,
          ai_highlight: "今日完成全部乘法计算并主动订正错题。",
          ai_detail: "数学进位环节比前两日更稳定。",
          ai_advice: "回家请让学员独立复述第 1 步和第 2 步引导。"
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal "published", MistakeGuideCard.find_by!(mistake_record_id: published_mistake_id).status

      # Mistake #2: earlier mistake on different topic -> Draft guide card (NOT published) + PracticeSheet
      post "/api/v1/staff/students/#{student.id}/mistakes",
        params: {
          subject: "语文",
          knowledge_tags: [ "4年级语文", "关联词运用" ],
          question_summary: "误用“因为……但是……”关联词",
          cause_diagnosis: "因果与转折关系混淆",
          recorded_date: (day_active - 2.days).iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      draft_mistake_id = json_body.dig("mistake", "id")

      patch "/api/v1/staff/students/#{student.id}/mistakes/#{draft_mistake_id}/status",
        params: { status: "corrected_on_site" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok

      # PracticeSheet ready (before expiry) for testing settlement block after expiry
      post "/api/v1/staff/students/#{student.id}/practice_sheets",
        params: { mistake_ids: [ published_mistake_id, draft_mistake_id ], question_count: 5, practice_date: day_active.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :created
      sheet_id = json_body.dig("practice_sheet", "id")

      # Populate L3 Manual Notes & AI Summary
      patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
        params: { manual_notes: manual_note_text, expected_lock_version: 0 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      Memory::ProfileSynthesizer.refresh_student!(student_id: student.id, reference_date: day_active)
      assert_nil StudentTutoringProfile.find_by!(student_id: student.id).frozen_at
    end

    # Phase 2: Travel past expiry (`day_expired`, care_expires_on = day_active + 3 < day_expired).
    travel_to day_expired.in_time_zone.change(hour: 19, min: 0) do
      # 1) ExpirySweepJob marks student expired AND freezes L3 profile with zero AI calls
      AiGateway.adapter.calls.clear
      Students::ExpirySweepJob.perform_now(today: day_expired)
      student.reload
      assert_equal Student::EXPIRED, student.lifecycle_status
      profile = StudentTutoringProfile.find_by!(student_id: student.id)
      assert_not_nil profile.frozen_at
      assert_empty AiGateway.adapter.calls

      # 2) Scheduled daily ReviewQueueSweepJob & weekly ProfileRefreshJob skip expired student with 0 AI calls!
      # Ensure active_peer has an expired peer vs active check: clear active_peer so ONLY expired student exists if testing 0 AI calls
      active_peer.update!(care_expires_on: day_expired - 1.day, lifecycle_status: Student::EXPIRED)

      AiGateway.adapter.calls.clear
      sweep_summary = Mistakes::ReviewQueueService.daily_sweep!(today: day_expired)
      assert_equal 0, sweep_summary[:eligible_student_count]
      assert_equal 0, sweep_summary[:due_total_count]

      refresh_summary = Memory::ProfileSynthesizer.batch_refresh_weekly!(reference_date: day_expired)
      assert_equal 0, refresh_summary[:refreshed_count]
      assert_operator refresh_summary[:skipped_inactive_count], :>=, 1
      assert_empty AiGateway.adapter.calls, "Scheduled weekly L3 refresh MUST make ZERO AI calls for expired students"

      # Staff review queue hides expired students
      get "/api/v1/staff/review_queue",
        params: { date: day_expired.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :ok
      assert_equal 0, json_body.dig("summary", "due_total_count")

      # 3) All write/AI triggers for expired student return 422 `student_not_in_care` with ZERO FakeAiAdapter calls!
      AiGateway.adapter.calls.clear

      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/settle_reviews",
        params: {
          failed_mistake_ids: [],
          idempotency_key: "expired_settle_blocked",
          review_date: day_expired.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      post "/api/v1/staff/students/#{student.id}/mistakes/#{published_mistake_id}/review",
        params: { outcome: "passed", review_date: day_expired.iso8601 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      post "/api/v1/staff/students/#{student.id}/mistakes/#{draft_mistake_id}/guide_card",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      patch "/api/v1/staff/students/#{student.id}/mistakes/#{draft_mistake_id}/guide_card",
        params: { step1_focus: "到期后篡改尝试" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/confirm_publish",
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      patch "/api/v1/staff/students/#{student.id}/tutoring_profile/manual_notes",
        params: { manual_notes: "到期后修改备注", expected_lock_version: 1 },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      post "/api/v1/staff/students/#{student.id}/tutoring_profile/feedbacks",
        params: { insight_key: "obs_1", correction_note: "到期后纠偏尝试" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "student_not_in_care", json_body["code"]

      assert_empty AiGateway.adapter.calls, "Blocked expired-student writes MUST trigger ZERO FakeAiAdapter calls"

      # Execution-time expiry guard: even if a MistakeGuideCard job runs AFTER expiration, ZERO AI calls fire
      queued_card = MistakeGuideCard.find_by!(mistake_record_id: draft_mistake_id)
      queued_card.update!(status: MistakeGuideCard::STATUS_QUEUED, fallback_reason: nil)
      Mistakes::GenerateGuideCardJob.perform_now(guide_card_id: queued_card.id)
      assert_equal MistakeGuideCard::STATUS_AI_FALLBACK, queued_card.reload.status
      assert_equal MistakeGuideCard::FALLBACK_REASON_STUDENT_NOT_IN_CARE, queued_card.fallback_reason
      assert_empty AiGateway.adapter.calls

      # 4) Bound Parent still reads historical sent DailyReports + Mistake Book + historically published
      # folded Guide Cards (while unpublished draft guide cards stay strictly 403!).
      get "/api/v1/parent/students/#{student.id}/daily_reports",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      assert_equal "sent", json_body.dig("report", "status")
      assert_not_nil json_body["readonly_expired_notice"]

      get "/api/v1/parent/students/#{student.id}/mistakes",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      assert_not_nil json_body["readonly_expired_notice"]
      m_pub = json_body["mistakes"].find { |m| m["id"] == published_mistake_id }
      m_draft = json_body["mistakes"].find { |m| m["id"] == draft_mistake_id }
      assert_not_nil m_pub["guide_card"]
      assert_equal "published", m_pub.dig("guide_card", "status")
      assert_equal true, m_pub.dig("guide_card", "answer_default_folded")
      assert_nil m_draft["guide_card"]

      get "/api/v1/parent/students/#{student.id}/mistakes/#{published_mistake_id}/guide_card",
        headers: auth_headers(fixture[:mom_token])
      assert_response :ok
      assert_equal true, json_body.dig("guide_card", "answer_default_folded")

      get "/api/v1/parent/students/#{student.id}/mistakes/#{draft_mistake_id}/guide_card",
        headers: auth_headers(fixture[:mom_token])
      assert_response :forbidden
      assert_equal "guide_card_not_published", json_body["code"]

      # 5) Authorized Campus Manager & Brand Owner read-only audit L1/L2/L3 (while unauthorized Campus B Manager gets 403)
      [ fixture[:mgr_a_token], fixture[:brand_owner_token] ].each do |auth_token|
        get "/api/v1/staff/students/#{student.id}/tutoring_profile",
          headers: auth_headers(auth_token)
        assert_response :ok
        assert_equal true, json_body["readonly_frozen"]
        assert_not_nil json_body["frozen_at"]
        assert_equal manual_note_text, json_body.dig("manual_zone", "manual_notes")
        assert_not_nil json_body["readonly_expired_notice"]

        get "/api/v1/staff/students/#{student.id}/learning_memory_audit",
          headers: auth_headers(auth_token)
        assert_response :ok
        assert_equal true, json_body["readonly_frozen"]
        assert_operator json_body.dig("l1_facts", "mistake_records").size, :>=, 2
      end

      get "/api/v1/staff/students/#{student.id}/tutoring_profile",
        headers: auth_headers(fixture[:mgr_b_token])
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]

      get "/api/v1/staff/students/#{student.id}/learning_memory_audit",
        headers: auth_headers(fixture[:mgr_b_token])
      assert_response :forbidden

      # 6) Student renewal immediately unfreezes L3 profile and restores the learning loop!
      post "/api/v1/manager/students/#{student.id}/renew",
        params: { extend_days: 30 },
        headers: auth_headers(fixture[:mgr_a_token]),
        as: :json
      assert_response :ok
      assert_equal Student::IN_CARE, json_body.dig("student", "lifecycle_status")
      assert_nil StudentTutoringProfile.find_by!(student_id: student.id).frozen_at

      # Tutor can immediately settle PracticeSheet reviews, edit manual notes, and run weekly refresh!
      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/settle_reviews",
        params: {
          failed_mistake_ids: [],
          idempotency_key: "post_renew_settle",
          review_date: day_expired.iso8601
        },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
      assert_response :ok
      assert_equal 2, json_body.dig("summary", "passed_count")

      AiGateway.adapter.calls.clear
      renewed_refresh = Memory::ProfileSynthesizer.batch_refresh_weekly!(reference_date: day_expired)
      assert_equal 1, renewed_refresh[:refreshed_count]
      assert_operator AiGateway.adapter.calls.size, :>=, 1
    end
  end

  private

  def setup_expiry_fixture(expiry_date:)
    campus_a = Campus.create!(name: "阳光总校", address: "学府路10号", contact_phone: "010-88881111")
    campus_b = Campus.create!(name: "星河分校", address: "科苑路20号", contact_phone: "010-88882222")

    class_a = SchoolClass.create!(campus: campus_a, school_name: "第一小学", grade: 4, class_number: 1)
    group_a = CareGroup.create!(campus: campus_a, name: "阳光四年级晚托组")

    brand_owner = User.create!(phone_number: "13800170001", display_name: "品牌总监", wechat_openid: "openid_bo_exp")
    brand_owner.user_roles.create!(role: User::MANAGER, active: true)

    mgr_a = User.create!(phone_number: "13800170002", display_name: "阳光店长", wechat_openid: "openid_ma_exp")
    mgr_a.user_roles.create!(role: User::MANAGER, active: true)
    ManagerCampusAssignment.create!(user: mgr_a, campus: campus_a, active: true)

    mgr_b = User.create!(phone_number: "13800170003", display_name: "星河店长", wechat_openid: "openid_mb_exp")
    mgr_b.user_roles.create!(role: User::MANAGER, active: true)
    ManagerCampusAssignment.create!(user: mgr_b, campus: campus_b, active: true)

    tutor_a = User.create!(phone_number: "13800170004", display_name: "陈老师", wechat_openid: "openid_ta_exp")
    tutor_a.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor_a, campus: campus_a, care_group: group_a, tutor_name: "陈老师", phone_number: tutor_a.phone_number, active: true)
    group_a.update!(lead_tutor_user: tutor_a)

    stu_expiring = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "周晨曦",
      nickname: "晨晨",
      grade: 4,
      care_expires_on: expiry_date
    )
    stu_active = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "赵宇航",
      nickname: "宇航",
      grade: 4,
      care_expires_on: expiry_date + 60.days
    )

    mom = User.create!(phone_number: "13911117777", display_name: "晨晨妈妈", wechat_openid: "openid_mom_exp")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_expiring, user: mom, relation_label: "妈妈", is_primary: true)

    {
      stu_expiring: stu_expiring,
      stu_active: stu_active,
      brand_owner_token: login_as_phone(brand_owner.phone_number),
      mgr_a_token: login_as_phone(mgr_a.phone_number),
      mgr_b_token: login_as_phone(mgr_b.phone_number),
      tutor_a_token: login_as_phone(tutor_a.phone_number),
      mom_token: login_as_phone(mom.phone_number)
    }
  end
end
