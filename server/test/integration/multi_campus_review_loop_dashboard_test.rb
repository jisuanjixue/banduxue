require "test_helper"

class MultiCampusReviewLoopDashboardTest < ActionDispatch::IntegrationTest
  test "returns accurate learning-loop execution metrics across periods, compares campuses for Brand Owner, enforces campus isolation for single-campus Manager, and blocks Tutor/Parent/Guest with 403" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 30) do
      fixture = setup_dashboard_fixture(today: today)
      campus_a = fixture[:campus_a]
      campus_b = fixture[:campus_b]

      # Campus A data inside default 7d window (today - 6.days .. today):
      # - 3 MistakeReviewEvents:
      #   * 1 stage 1 -> 2 (passed, 1 day ago)
      #   * 1 stage 3 -> 4 mastered (passed, 2 days ago)
      #   * 1 stage 3 -> 0 pending (failed, today)
      # - Active in-care overdue backlog on Campus A: 1 overdue mistake (`next_review_on = today - 2.days`) + 1 due_today (`today`)
      # - Expired student overdue mistake on Campus A MUST be ignored!
      # - Guide cards on Campus A inside 7d window:
      #   * 2 ready draft/published (1 cache_hit = true, 1 cache_hit = false)
      #   * 1 ai_fallback (`fallback_reason: "ai_timeout"`)
      # Expected Campus A metrics (7d):
      #   completed_review_events_count = 3, overdue_backlog_count = 1, due_today_count = 1
      #   review_on_time_rate_percent = round(3 / (3 + 1) * 100) = 75
      #   stage_3_review_attempts_count = 2, graduated_21d_count = 1 -> mastery_graduation_rate_percent = 50
      #   guide_card_total_count = 3, fallback_count = 1 (33%), timeout_fallback_count = 1 (33%), cache_hit_count = 1 (33%)
      seed_mistake_and_event!(
        campus: campus_a,
        student: fixture[:stu_a],
        actor: fixture[:tutor_a],
        stage_before: 1,
        stage_after: 2,
        outcome: MistakeReviewEvent::OUTCOME_PASSED,
        recorded_at: (today - 1.day).in_time_zone.change(hour: 18),
        guide_card_status: MistakeGuideCard::STATUS_DRAFT,
        cache_hit: false
      )
      seed_mistake_and_event!(
        campus: campus_a,
        student: fixture[:stu_a],
        actor: fixture[:tutor_a],
        stage_before: 3,
        stage_after: 4,
        outcome: MistakeReviewEvent::OUTCOME_PASSED,
        recorded_at: (today - 2.days).in_time_zone.change(hour: 18),
        guide_card_status: MistakeGuideCard::STATUS_PUBLISHED,
        cache_hit: true
      )
      seed_mistake_and_event!(
        campus: campus_a,
        student: fixture[:stu_a],
        actor: fixture[:tutor_a],
        stage_before: 3,
        stage_after: 0,
        outcome: MistakeReviewEvent::OUTCOME_FAILED,
        recorded_at: today.in_time_zone.change(hour: 18),
        guide_card_status: MistakeGuideCard::STATUS_AI_FALLBACK,
        fallback_reason: MistakeGuideCard::FALLBACK_REASON_AI_TIMEOUT,
        cache_hit: false
      )

      # Campus A overdue + due_today in-care mistakes + expired overdue mistake (ignored)
      create_queue_mistake!(campus: campus_a, student: fixture[:stu_a], actor: fixture[:tutor_a], next_review_on: today - 2.days)
      create_queue_mistake!(campus: campus_a, student: fixture[:stu_a], actor: fixture[:tutor_a], next_review_on: today)
      create_queue_mistake!(campus: campus_a, student: fixture[:stu_a_expired], actor: fixture[:tutor_a], next_review_on: today - 4.days)

      # Older Campus A event outside 7d window (15 days ago) -> ONLY counted when period_days=30!
      seed_mistake_and_event!(
        campus: campus_a,
        student: fixture[:stu_a],
        actor: fixture[:tutor_a],
        stage_before: 3,
        stage_after: 4,
        outcome: MistakeReviewEvent::OUTCOME_PASSED,
        recorded_at: (today - 15.days).in_time_zone.change(hour: 18),
        guide_card_status: nil
      )

      # Campus B data inside 7d window:
      # - 1 completed event (stage 3 -> 4 passed)
      # - 0 overdue backlog -> 100% review_on_time_rate_percent, 100% mastery_graduation_rate_percent
      # - 1 published guide card (cache_hit: true, no fallback) -> 0% fallback, 100% cache_hit
      seed_mistake_and_event!(
        campus: campus_b,
        student: fixture[:stu_b],
        actor: fixture[:tutor_b],
        stage_before: 3,
        stage_after: 4,
        outcome: MistakeReviewEvent::OUTCOME_PASSED,
        recorded_at: (today - 1.day).in_time_zone.change(hour: 19),
        guide_card_status: MistakeGuideCard::STATUS_PUBLISHED,
        cache_hit: true
      )

      # 1) Non-manager roles (Tutor, Parent, Guest) strictly receive 403 Forbidden
      [ fixture[:tutor_a_token], fixture[:mom_token], fixture[:guest_token] ].each do |token|
        get "/api/v1/manager/supervision_dashboard",
          params: { date: today.iso8601, period_days: 7 },
          headers: auth_headers(token)
        assert_response :forbidden
      end

      # Invalid period_days rejected cleanly with 422
      get "/api/v1/manager/supervision_dashboard",
        params: { date: today.iso8601, period_days: 99 },
        headers: auth_headers(fixture[:brand_owner_token])
      assert_response :unprocessable_entity
      assert_equal "invalid_period_days", json_body["code"]

      # 2) Brand Owner full-brand summary (7d): Campus A + Campus B combined + horizontal campus comparison
      get "/api/v1/manager/supervision_dashboard",
        params: { date: today.iso8601, period_days: 7 },
        headers: auth_headers(fixture[:brand_owner_token])
      assert_response :ok
      assert_equal "brand_owner", json_body["scope_mode"]
      assert_equal true, json_body["can_view_all_campuses"]
      assert_equal "全部校区", json_body["selected_campus_name"]
      assert_equal 2, json_body["campuses"].size

      metrics_7d = json_body["learning_loop_metrics"]
      assert_equal 7, metrics_7d["period_days"]
      assert_equal 4, metrics_7d["completed_review_events_count"]
      assert_equal 1, metrics_7d["overdue_backlog_count"]
      assert_equal 1, metrics_7d["due_today_count"]
      assert_equal 80, metrics_7d["review_on_time_rate_percent"] # 4 / (4 + 1)
      assert_equal 3, metrics_7d["stage_3_review_attempts_count"]
      assert_equal 2, metrics_7d["graduated_21d_count"]
      assert_equal 67, metrics_7d["mastery_graduation_rate_percent"] # 2 / 3
      assert_equal 4, metrics_7d["guide_card_total_count"]
      assert_equal 1, metrics_7d["guide_card_fallback_count"]
      assert_equal 25, metrics_7d["guide_card_fallback_rate_percent"]
      assert_equal 1, metrics_7d["guide_card_timeout_fallback_count"]
      assert_equal 25, metrics_7d["guide_card_timeout_fallback_rate_percent"]
      assert_equal 2, metrics_7d["guide_card_cache_hit_count"]
      assert_equal 50, metrics_7d["guide_card_cache_hit_rate_percent"]

      comparisons = json_body["campus_comparisons"]
      assert_equal 2, comparisons.size
      # Campus A sorted first because overdue_backlog_count (1) > Campus B (0)
      assert_equal campus_a.id, comparisons[0]["campus_id"]
      assert_equal 75, comparisons[0]["review_on_time_rate_percent"]
      assert_equal 50, comparisons[0]["mastery_graduation_rate_percent"]
      assert_equal 33, comparisons[0]["guide_card_fallback_rate_percent"]
      assert_equal 33, comparisons[0]["guide_card_cache_hit_rate_percent"]

      assert_equal campus_b.id, comparisons[1]["campus_id"]
      assert_equal 100, comparisons[1]["review_on_time_rate_percent"]
      assert_equal 100, comparisons[1]["mastery_graduation_rate_percent"]
      assert_equal 0, comparisons[1]["guide_card_fallback_rate_percent"]
      assert_equal 100, comparisons[1]["guide_card_cache_hit_rate_percent"]

      # Brand Owner switching to single campus A with period_days=30 includes the 15-days-ago graduation event!
      get "/api/v1/manager/supervision_dashboard",
        params: { campus_id: campus_a.id, date: today.iso8601, period_days: 30 },
        headers: auth_headers(fixture[:brand_owner_token])
      assert_response :ok
      metrics_a_30d = json_body["learning_loop_metrics"]
      assert_equal 30, metrics_a_30d["period_days"]
      assert_equal 4, metrics_a_30d["completed_review_events_count"]
      assert_equal 1, metrics_a_30d["overdue_backlog_count"]
      assert_equal 80, metrics_a_30d["review_on_time_rate_percent"] # 4 / (4 + 1)
      assert_equal 3, metrics_a_30d["stage_3_review_attempts_count"]
      assert_equal 2, metrics_a_30d["graduated_21d_count"]
      assert_equal 67, metrics_a_30d["mastery_graduation_rate_percent"]

      # 3) Single-campus Manager strictly restricted to authorized Campus A!
      get "/api/v1/manager/supervision_dashboard",
        params: { date: today.iso8601, period_days: 7 },
        headers: auth_headers(fixture[:mgr_a_token])
      assert_response :ok
      assert_equal "campus_manager", json_body["scope_mode"]
      assert_equal false, json_body["can_view_all_campuses"]
      assert_equal [ campus_a.id ], json_body["campuses"].map { |c| c["id"] }
      assert_equal [ campus_a.id ], json_body["campus_comparisons"].map { |c| c["campus_id"] }
      assert_equal 3, json_body.dig("learning_loop_metrics", "completed_review_events_count")
      assert_equal 75, json_body.dig("learning_loop_metrics", "review_on_time_rate_percent")

      # Single-campus Manager passing unauthorized Campus B ID receives 403!
      get "/api/v1/manager/supervision_dashboard",
        params: { campus_id: campus_b.id, date: today.iso8601, period_days: 7 },
        headers: auth_headers(fixture[:mgr_a_token])
      assert_response :forbidden
      assert_equal "campus_access_denied", json_body["code"]
    end
  end

  private

  def seed_mistake_and_event!(
    campus:,
    student:,
    actor:,
    stage_before:,
    stage_after:,
    outcome:,
    recorded_at:,
    guide_card_status: nil,
    fallback_reason: nil,
    cache_hit: false
  )
    mistake = MistakeRecord.create!(
      campus: campus,
      student: student,
      recorded_date: recorded_at.to_date - 3.days,
      grade: student.grade,
      subject: "数学",
      question_summary: "dashboard seed #{SecureRandom.hex(4)}",
      knowledge_tags: [ "#{student.grade}年级数学", "计算训练" ],
      cause_diagnosis: "粗心漏算",
      status: stage_after == 4 ? MistakeRecord::STATUS_MASTERED : (stage_after == 0 ? MistakeRecord::STATUS_PENDING : MistakeRecord::STATUS_CORRECTED),
      review_stage: stage_after,
      next_review_on: stage_after.between?(1, 3) ? recorded_at.to_date + 7.days : nil,
      status_updated_at: recorded_at,
      status_updated_by_user: actor,
      source: MistakeRecord::SOURCE_MANUAL,
      created_by_user: actor,
      updated_by_user: actor
    )

    MistakeReviewEvent.create!(
      campus: campus,
      student: student,
      mistake_record: mistake,
      operator_user: actor,
      stage_before: stage_before,
      stage_after: stage_after,
      status_before: MistakeRecord::STATUS_CORRECTED,
      status_after: mistake.status,
      outcome: outcome,
      source: MistakeReviewEvent::SOURCE_MANUAL,
      recorded_at: recorded_at
    )

    if guide_card_status.present?
      MistakeGuideCard.create!(
        campus: campus,
        student: student,
        mistake_record: mistake,
        status: guide_card_status,
        prompt_version: "v1",
        content_hash: Digest::SHA256.hexdigest("seed-#{mistake.id}"),
        cache_hit: cache_hit,
        cache_eligible: guide_card_status != MistakeGuideCard::STATUS_AI_FALLBACK,
        fallback_reason: fallback_reason,
        trigger_source: MistakeGuideCard::TRIGGER_MANUAL,
        step1_focus: "圈出条件",
        step2_hint: "提示思路",
        step3_mini_check: "同类检验",
        folded_answer: "参考答案",
        answer_default_folded: true,
        generated_at: recorded_at,
        approved_at: guide_card_status == MistakeGuideCard::STATUS_PUBLISHED ? recorded_at : nil,
        approved_by_user: guide_card_status == MistakeGuideCard::STATUS_PUBLISHED ? actor : nil,
        published_via: guide_card_status == MistakeGuideCard::STATUS_PUBLISHED ? MistakeGuideCard::PUBLISHED_VIA_DAILY_REPORT : nil
      )
    end
  end

  def create_queue_mistake!(campus:, student:, actor:, next_review_on:)
    MistakeRecord.create!(
      campus: campus,
      student: student,
      recorded_date: next_review_on - 3.days,
      grade: student.grade,
      subject: "语文",
      question_summary: "overdue queue item #{SecureRandom.hex(4)}",
      knowledge_tags: [ "#{student.grade}年级语文", "阅读理解" ],
      cause_diagnosis: "审题遗漏",
      status: MistakeRecord::STATUS_CORRECTED,
      review_stage: MistakeRecord::REVIEW_STAGE_DAY_3,
      next_review_on: next_review_on,
      status_updated_at: Time.current,
      status_updated_by_user: actor,
      source: MistakeRecord::SOURCE_MANUAL,
      created_by_user: actor,
      updated_by_user: actor
    )
  end

  def setup_dashboard_fixture(today: Date.current)
    campus_a = Campus.create!(name: "阳光总校", address: "学府路10号", contact_phone: "010-88881111")
    campus_b = Campus.create!(name: "星河分校", address: "科苑路20号", contact_phone: "010-88882222")

    class_a = SchoolClass.create!(campus: campus_a, school_name: "第一小学", grade: 4, class_number: 1)
    class_b = SchoolClass.create!(campus: campus_b, school_name: "星河小学", grade: 4, class_number: 2)

    group_a = CareGroup.create!(campus: campus_a, name: "阳光晚托组")
    group_b = CareGroup.create!(campus: campus_b, name: "星河晚托组")

    brand_owner = User.create!(phone_number: "13800180001", display_name: "品牌创始人", wechat_openid: "openid_bo_db")
    brand_owner.user_roles.create!(role: User::MANAGER, active: true)

    mgr_a = User.create!(phone_number: "13800180002", display_name: "阳光店长", wechat_openid: "openid_ma_db")
    mgr_a.user_roles.create!(role: User::MANAGER, active: true)
    ManagerCampusAssignment.create!(user: mgr_a, campus: campus_a, active: true)

    tutor_a = User.create!(phone_number: "13800180003", display_name: "李老师", wechat_openid: "openid_ta_db")
    tutor_a.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor_a, campus: campus_a, care_group: group_a, tutor_name: "李老师", phone_number: tutor_a.phone_number, active: true)
    group_a.update!(lead_tutor_user: tutor_a)

    tutor_b = User.create!(phone_number: "13800180004", display_name: "周老师", wechat_openid: "openid_tb_db")
    tutor_b.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor_b, campus: campus_b, care_group: group_b, tutor_name: "周老师", phone_number: tutor_b.phone_number, active: true)
    group_b.update!(lead_tutor_user: tutor_b)

    stu_a = Student.create!(campus: campus_a, school_class: class_a, care_group: group_a, full_name: "张子琪", nickname: "琪琪", grade: 4, care_expires_on: today + 60.days)
    stu_a_expired = Student.create!(campus: campus_a, school_class: class_a, care_group: group_a, full_name: "王到期", nickname: "期期", grade: 4, care_expires_on: today - 3.days, lifecycle_status: Student::EXPIRED)
    stu_b = Student.create!(campus: campus_b, school_class: class_b, care_group: group_b, full_name: "刘星辰", nickname: "辰辰", grade: 4, care_expires_on: today + 60.days)

    mom = User.create!(phone_number: "13911118888", display_name: "琪琪妈妈", wechat_openid: "openid_mom_db")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_a, user: mom, relation_label: "妈妈", is_primary: true)

    guest = User.create!(phone_number: "13700180099", display_name: "访客", wechat_openid: "openid_guest_db")

    {
      campus_a: campus_a,
      campus_b: campus_b,
      stu_a: stu_a,
      stu_a_expired: stu_a_expired,
      stu_b: stu_b,
      tutor_a: tutor_a,
      tutor_b: tutor_b,
      brand_owner_token: login_as_phone(brand_owner.phone_number),
      mgr_a_token: login_as_phone(mgr_a.phone_number),
      tutor_a_token: login_as_phone(tutor_a.phone_number),
      mom_token: login_as_phone(mom.phone_number),
      guest_token: login_as_phone(guest.phone_number)
    }
  end
end
