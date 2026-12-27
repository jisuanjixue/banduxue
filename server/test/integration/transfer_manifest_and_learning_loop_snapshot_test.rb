require "test_helper"

# Regression tests verifying Candidate 5 (Students::CampusOwnershipManifest + Manager::LearningLoopSnapshot):
# 1) Exhaustive 17-table schema coverage guard and transaction/ordering invariants
# 2) Cross-campus migration of unsettled PracticeSheets, active MistakeExtractions, and active-linked MediaAssets
#    while preserving settled sheets & historical DailyReport media on the originating campus
# 3) Strictly 3 SQL queries total inside Manager::LearningLoopSnapshot.fetch (both with and without CareGroup filter)
class TransferManifestAndLearningLoopSnapshotTest < ActionDispatch::IntegrationTest
  test "CampusOwnershipManifest verifies schema coverage, enforces preconditions, and migrates active sheets, extractions, and media cleanly" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 0) do
      # 1) Schema completeness guard covers all 17 (student_id, campus_id) tables in PostgreSQL
      assert Students::CampusOwnershipManifest.verify_schema_completeness!

      fixture = setup_manifest_fixture(today: today)
      student = fixture[:student]
      campus_a = fixture[:campus_a]
      campus_b = fixture[:campus_b]

      # Precondition guards: outside DB transaction raises TransactionRequiredError; campus mismatch raises ArgumentError
      # Temporarily report 0 open transactions because Rails transactional tests wrap each test in an outer transaction.
      conn = ActiveRecord::Base.connection
      original_open_transactions = conn.method(:open_transactions)
      conn.define_singleton_method(:open_transactions) { 0 }
      begin
        assert_raises(Students::CampusOwnershipManifest::TransactionRequiredError) do
          Students::CampusOwnershipManifest.migrate_for_transfer!(student: student, to_campus_id: campus_b.id)
        end
      ensure
        conn.define_singleton_method(:open_transactions, original_open_transactions)
      end
      ActiveRecord::Base.transaction do
        assert_raises(ArgumentError) do
          Students::CampusOwnershipManifest.migrate_for_transfer!(student: student, to_campus_id: campus_b.id)
        end
      end

      # Seed active mistake + its source MediaAsset
      mistake_asset = create_media_asset!(owner: fixture[:tutor_a], student: student, campus: campus_a, category: "homework")
      active_mistake = MistakeRecord.create!(
        campus: campus_a,
        student: student,
        source_media_asset: mistake_asset,
        recorded_date: today - 1.day,
        grade: 4,
        subject: "数学",
        question_summary: "25 × 16 简便计算拆分漏括号",
        knowledge_tags: [ "4年级数学", "乘法分配律" ],
        cause_diagnosis: "运算律括号遗漏",
        status: MistakeRecord::STATUS_PENDING,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor_a],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor_a],
        updated_by_user: fixture[:tutor_a]
      )

      # Seed an active/retryable MistakeExtraction + its MediaAsset (should migrate)
      extraction_asset = create_media_asset!(owner: fixture[:tutor_a], student: student, campus: campus_a, category: "homework")
      active_extraction = MistakeExtraction.create!(
        campus: campus_a,
        student: student,
        media_asset: extraction_asset,
        recorded_date: today,
        status: MistakeExtraction::STATUS_FAILED,
        error_code: "timeout",
        error_message: "重试识题中",
        requested_by_user: fixture[:tutor_a]
      )

      # Seed 1 unsettled PracticeSheet + PDF MediaAsset (should migrate) AND 1 settled PracticeSheet + PDF MediaAsset (should stay)
      unsettled_pdf = create_media_asset!(owner: fixture[:tutor_a], student: student, campus: campus_a, category: "practice_sheet")
      unsettled_sheet = PracticeSheet.create!(
        campus: campus_a,
        student: student,
        created_by_user: fixture[:tutor_a],
        title: "待结算巩固卷",
        practice_date: today,
        question_count: 5,
        status: PracticeSheet::STATUS_READY,
        source_mistake_ids: [ active_mistake.id ],
        pdf_media_asset: unsettled_pdf
      )

      settled_pdf = create_media_asset!(owner: fixture[:tutor_a], student: student, campus: campus_a, category: "practice_sheet")
      settled_sheet = PracticeSheet.create!(
        campus: campus_a,
        student: student,
        created_by_user: fixture[:tutor_a],
        title: "原校区已结算卷",
        practice_date: today - 4.days,
        question_count: 5,
        status: PracticeSheet::STATUS_READY,
        source_mistake_ids: [ active_mistake.id ],
        pdf_media_asset: settled_pdf
      )
      MistakeReviewBatch.create!(
        campus: campus_a,
        student: student,
        practice_sheet: settled_sheet,
        operator_user: fixture[:tutor_a],
        idempotency_key: "hist-batch-1",
        total_count: 1,
        passed_count: 1,
        failed_count: 0,
        mastered_count: 0,
        summary_payload: {},
        settled_at: Time.current - 4.days
      )

      # Seed historical sent DailyReport + its MediaAsset (must stay on originating Campus A)
      hist_photo_asset = create_media_asset!(owner: fixture[:tutor_a], student: student, campus: campus_a, category: "homework")
      hist_report = DailyReport.create!(
        campus: campus_a,
        student: student,
        care_group: fixture[:group_a],
        report_date: today - 3.days,
        grade_band: DailyReport::GRADE_BAND_UPPER,
        status: DailyReport::STATUS_SENT,
        ai_highlight: "历史日报亮点",
        ai_detail: "历史日报详情",
        ai_advice: "历史日报建议",
        operator_user: fixture[:tutor_a],
        sent_by_user: fixture[:tutor_a],
        sent_at: Time.current - 3.days
      )
      DailyReportPhoto.create!(daily_report: hist_report, media_asset: hist_photo_asset, position: 1)

      # Execute transfer via HTTP endpoint
      post "/api/v1/manager/students/#{student.id}/transfer",
        params: {
          target_campus_id: campus_b.id,
          target_school_class_id: fixture[:class_b].id,
          target_care_group_id: fixture[:group_b].id,
          reason: "转入高新校区跟进未结错题与巩固练习卷"
        },
        headers: auth_headers(fixture[:brand_owner_token]),
        as: :json
      assert_response :ok

      counts = json_body.dig("transfer", "migrated_counts")
      assert_equal 1, counts["active_mistakes_count"]
      assert_equal 1, counts["active_practice_sheets_count"]
      assert_equal 1, counts["active_extractions_count"]
      assert_equal 3, counts["active_media_assets_count"]

      # Active sheet, active extraction, and 3 active-linked media assets moved to Campus B
      assert_equal campus_b.id, unsettled_sheet.reload.campus_id
      assert_equal campus_b.id, active_extraction.reload.campus_id
      assert_equal campus_b.id, mistake_asset.reload.campus_id
      assert_equal campus_b.id, extraction_asset.reload.campus_id
      assert_equal campus_b.id, unsettled_pdf.reload.campus_id

      # Settled sheet, settled PDF, historical report & report photo stayed on Campus A
      assert_equal campus_a.id, settled_sheet.reload.campus_id
      assert_equal campus_a.id, settled_pdf.reload.campus_id
      assert_equal campus_a.id, hist_report.reload.campus_id
      assert_equal campus_a.id, hist_photo_asset.reload.campus_id

      # Target Campus B Tutor passes media authorization on active sheet PDF; Campus A Tutor is denied
      tutor_a_scope = Access::Scope.new(user: fixture[:tutor_a], active_role: User::TUTOR)
      tutor_b_scope = Access::Scope.new(user: fixture[:tutor_b], active_role: User::TUTOR)
      assert tutor_b_scope.media_accessible?(unsettled_pdf)
      assert_not tutor_a_scope.media_accessible?(unsettled_pdf)
    end
  end

  test "LearningLoopSnapshot runs strictly 3 single-pass SQL queries with and without care_group_id and rejects unauthorized scoped_campus_ids" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 30) do
      fixture = setup_manifest_fixture(today: today)
      campus_a = fixture[:campus_a]
      campus_b = fixture[:campus_b]
      group_a2 = CareGroup.create!(campus: campus_a, name: "阳光二组")

      student_b = Student.create!(
        campus: campus_b,
        school_class: fixture[:class_b],
        care_group: fixture[:group_b],
        full_name: "李星辰",
        nickname: "星辰",
        grade: 4,
        care_expires_on: today + 30.days,
        lifecycle_status: Student::IN_CARE
      )

      # Active overdue mistake in group_a & due_today mistake in group_a2
      m_a = MistakeRecord.create!(
        campus: campus_a,
        student: fixture[:student],
        recorded_date: today - 4.days,
        grade: 4,
        subject: "数学",
        question_summary: "乘法分配律逾期题",
        knowledge_tags: [ "4年级数学", "乘法分配律" ],
        cause_diagnosis: "漏乘括号第二项",
        status: MistakeRecord::STATUS_CORRECTED,
        review_stage: MistakeRecord::REVIEW_STAGE_DAY_21,
        next_review_on: today - 1.day,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor_a],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor_a],
        updated_by_user: fixture[:tutor_a]
      )
      MistakeReviewEvent.create!(
        campus: campus_a,
        student: fixture[:student],
        mistake_record: m_a,
        operator_user: fixture[:tutor_a],
        stage_before: MistakeRecord::REVIEW_STAGE_DAY_21,
        stage_after: MistakeRecord::REVIEW_STAGE_MASTERED,
        status_before: MistakeRecord::STATUS_CORRECTED,
        status_after: MistakeRecord::STATUS_MASTERED,
        outcome: MistakeReviewEvent::OUTCOME_PASSED,
        source: MistakeReviewEvent::SOURCE_MANUAL,
        recorded_at: Time.current
      )
      MistakeRecord.where(id: m_a.id).update_all(status: MistakeRecord::STATUS_CORRECTED, review_stage: MistakeRecord::REVIEW_STAGE_DAY_7, next_review_on: today - 1.day)

      MistakeGuideCard.create!(
        campus: campus_a,
        student: fixture[:student],
        mistake_record: m_a,
        prompt_version: "v1",
        status: MistakeGuideCard::STATUS_AI_FALLBACK,
        fallback_reason: MistakeGuideCard::FALLBACK_REASON_AI_TIMEOUT,
        step1_focus: "s1",
        step2_hint: "s2",
        step3_mini_check: "s3",
        folded_answer: "ans",
        created_by_user: fixture[:tutor_a],
        updated_by_user: fixture[:tutor_a],
        generated_at: Time.current
      )

      # Campus B due today
      MistakeRecord.create!(
        campus: campus_b,
        student: student_b,
        recorded_date: today - 3.days,
        grade: 4,
        subject: "语文",
        question_summary: "近义词辨析",
        knowledge_tags: [ "4年级语文", "近义词" ],
        cause_diagnosis: "语境理解不准",
        status: MistakeRecord::STATUS_CORRECTED,
        review_stage: MistakeRecord::REVIEW_STAGE_DAY_3,
        next_review_on: today,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor_b],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor_b],
        updated_by_user: fixture[:tutor_b]
      )

      # Student in group_a2 (so filtering group_a excludes it)
      stu_a2 = Student.create!(
        campus: campus_a,
        school_class: fixture[:class_a],
        care_group: group_a2,
        full_name: "陈二",
        nickname: "二宝",
        grade: 4,
        care_expires_on: today + 30.days,
        lifecycle_status: Student::IN_CARE
      )
      MistakeRecord.create!(
        campus: campus_a,
        student: stu_a2,
        recorded_date: today - 3.days,
        grade: 4,
        subject: "英语",
        question_summary: "二组今日到期题",
        knowledge_tags: [ "4年级英语", "一般现在时" ],
        cause_diagnosis: "漏s",
        status: MistakeRecord::STATUS_CORRECTED,
        review_stage: MistakeRecord::REVIEW_STAGE_DAY_3,
        next_review_on: today,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor_a],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor_a],
        updated_by_user: fixture[:tutor_a]
      )

      # Guard against unauthorized scoped_campus_ids
      assert_raises(ArgumentError) do
        Manager::LearningLoopSnapshot.fetch(
          campuses: [ campus_a ],
          scoped_campus_ids: [ campus_a.id, campus_b.id ],
          target_date: today,
          period_days: 7
        )
      end

      # Unfiltered call: strictly 3 SQL queries
      unfiltered_queries = capture_snapshot_sql do
        Manager::LearningLoopSnapshot.fetch(
          campuses: [ campus_a, campus_b ],
          scoped_campus_ids: [ campus_a.id, campus_b.id ],
          target_date: today,
          period_days: 7
        )
      end
      assert_equal 3, unfiltered_queries[:sql].size, "Expected 3 SQL queries without group filter, got: #{unfiltered_queries[:sql].inspect}"

      # Group-filtered call: STILL strictly 3 SQL queries (down from 18!)
      filtered_queries = capture_snapshot_sql do
        Manager::LearningLoopSnapshot.fetch(
          campuses: [ campus_a, campus_b ],
          scoped_campus_ids: [ campus_a.id ],
          care_group_id: fixture[:group_a].id,
          target_date: today,
          period_days: 7
        )
      end
      assert_equal 3, filtered_queries[:sql].size, "Expected 3 SQL queries with group filter, got: #{filtered_queries[:sql].inspect}"

      snap = filtered_queries[:result]
      assert_equal 1, snap.learning_loop_metrics[:completed_review_events_count]
      assert_equal 1, snap.learning_loop_metrics[:overdue_backlog_count]
      assert_equal 0, snap.learning_loop_metrics[:due_today_count] # group_a2 due_today is excluded
      assert_equal 100, snap.learning_loop_metrics[:mastery_graduation_rate_percent]
      assert_equal 100, snap.learning_loop_metrics[:guide_card_timeout_fallback_rate_percent]
      # Meanwhile campus_comparisons still shows Campus A full due_today (1) & Campus B (1)
      comp_a = snap.campus_comparisons.find { |c| c[:campus_id] == campus_a.id }
      comp_b = snap.campus_comparisons.find { |c| c[:campus_id] == campus_b.id }
      assert_equal 1, comp_a[:due_today_count]
      assert_equal 1, comp_b[:due_today_count]

      # Verify HTTP dashboard endpoint end-to-end
      get "/api/v1/manager/supervision_dashboard",
        params: { campus_id: campus_a.id, care_group_id: fixture[:group_a].id, period_days: 7 },
        headers: auth_headers(fixture[:brand_owner_token])
      assert_response :ok
      assert_equal 0, json_body.dig("learning_loop_metrics", "due_today_count")
      assert_equal 1, json_body.dig("learning_loop_metrics", "completed_review_events_count")
      assert_equal 2, json_body["campus_comparisons"].size
    end
  end

  private

  def capture_snapshot_sql
    queries = []
    callback = ->(_name, _start, _finish, _id, payload) do
      return if payload[:name] == "SCHEMA"

      sql = payload[:sql].to_s
      return unless sql.start_with?("SELECT")
      next unless sql.include?("FILTER") || sql.include?("mistake_review_events") || sql.include?("mistake_records") || sql.include?("mistake_guide_cards")

      queries << sql
    end

    result = nil
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      result = yield
    end
    { sql: queries, result: result }
  end

  def create_media_asset!(owner:, student:, campus:, category:)
    MediaAsset.create!(
      uploaded_by: owner,
      owner_user: owner,
      student: student,
      campus: campus,
      category: category,
      moderation_status: "approved"
    )
  end

  def setup_manifest_fixture(today: Date.current)
    campus_a = Campus.create!(name: "阳光总校", address: "学府路1号", contact_phone: "028-88881111", status: "open")
    campus_b = Campus.create!(name: "高新分校", address: "高新大道2号", contact_phone: "028-88882222", status: "open")

    class_a = SchoolClass.create!(campus: campus_a, school_name: "阳光小学", grade: 4, class_number: 1)
    class_b = SchoolClass.create!(campus: campus_b, school_name: "高新小学", grade: 4, class_number: 2)

    group_a = CareGroup.create!(campus: campus_a, name: "阳光一组")
    group_b = CareGroup.create!(campus: campus_b, name: "高新一组")

    brand_owner = User.create!(phone_number: "13800198001", display_name: "品牌负责人", wechat_openid: "openid_bo_c5")
    brand_owner.user_roles.create!(role: User::MANAGER, active: true)

    tutor_a = User.create!(phone_number: "13800198002", display_name: "李老师", wechat_openid: "openid_ta_c5")
    tutor_a.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor_a, campus: campus_a, care_group: group_a, tutor_name: "李老师", phone_number: tutor_a.phone_number, active: true)
    group_a.update!(lead_tutor_user: tutor_a)

    tutor_b = User.create!(phone_number: "13800198003", display_name: "周老师", wechat_openid: "openid_tb_c5")
    tutor_b.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor_b, campus: campus_b, care_group: group_b, tutor_name: "周老师", phone_number: tutor_b.phone_number, active: true)
    group_b.update!(lead_tutor_user: tutor_b)

    student = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "张一凡",
      nickname: "一凡",
      grade: 4,
      care_expires_on: today + 30.days,
      lifecycle_status: Student::IN_CARE
    )

    {
      campus_a: campus_a,
      campus_b: campus_b,
      class_a: class_a,
      class_b: class_b,
      group_a: group_a,
      group_b: group_b,
      tutor_a: tutor_a,
      tutor_b: tutor_b,
      student: student,
      brand_owner_token: login_as_phone(brand_owner.phone_number)
    }
  end
end
