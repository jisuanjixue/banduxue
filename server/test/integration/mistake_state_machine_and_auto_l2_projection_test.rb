require "test_helper"

# Integration tests verifying Candidate 4:
# 1) Direct MistakeRecord & MistakeReviewEvent mutations automatically maintain L2 StudentKnowledgeSnapshots
# 2) Shallow pass-throughs removed from Mistakes::ReviewQueueService and unified via Mistakes::StateMachine
# 3) Batch settlement coalesces L2 sync cleanly and restricts SQL exclusively to affected subjects
class MistakeStateMachineAndAutoL2ProjectionTest < ActionDispatch::IntegrationTest
  test "direct MistakeRecord and MistakeReviewEvent persistence automatically syncs and cleans up L2 snapshots" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 0) do
      fixture = setup_l2_fixture(today: today)
      student = fixture[:student]

      # 1) Direct MistakeRecord.create! auto-projects L2 snapshot (zero manual sync calls)
      math_mistake = MistakeRecord.create!(
        campus: fixture[:campus],
        student: student,
        recorded_date: today,
        grade: 4,
        subject: "数学",
        question_summary: "45 × 12 进位漏加",
        knowledge_tags: [ "4年级数学", "两位数乘法" ],
        cause_diagnosis: "十位对齐疏忽",
        status: MistakeRecord::STATUS_PENDING,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor],
        updated_by_user: fixture[:tutor]
      )

      math_snap = StudentKnowledgeSnapshot.find_by(student: student, subject: "数学", knowledge_code: "MATH:两位数乘法")
      assert_not_nil math_snap
      assert_equal 1, math_snap.total_mistakes_count
      assert_in_delta 15.0, math_snap.mastery_score.to_f, 0.01

      # 2) Direct subject & tag reassignment cleans empty Math bucket and creates Chinese bucket
      math_mistake.update!(
        subject: "语文",
        knowledge_tags: [ "4年级语文", "修改病句" ]
      )
      assert_nil StudentKnowledgeSnapshot.find_by(student: student, subject: "数学", knowledge_code: "MATH:两位数乘法")
      cn_snap = StudentKnowledgeSnapshot.find_by(student: student, subject: "语文", knowledge_code: "CN:修改病句")
      assert_not_nil cn_snap
      assert_equal 1, cn_snap.total_mistakes_count

      # 3) Direct MistakeReviewEvent.create! auto-updates pass/fail counters on L2 snapshot
      MistakeReviewEvent.create!(
        campus: fixture[:campus],
        student: student,
        mistake_record: math_mistake,
        mistake_review_batch: nil,
        practice_sheet: nil,
        operator_user: fixture[:tutor],
        stage_before: MistakeRecord::REVIEW_STAGE_UNSCHEDULED,
        stage_after: MistakeRecord::REVIEW_STAGE_DAY_3,
        status_before: MistakeRecord::STATUS_PENDING,
        status_after: MistakeRecord::STATUS_CORRECTED,
        outcome: MistakeReviewEvent::OUTCOME_PASSED,
        source: MistakeReviewEvent::SOURCE_MANUAL,
        recorded_at: Time.current
      )
      cn_snap.reload
      assert_equal 1, cn_snap.review_pass_count
      assert_equal 0, cn_snap.review_fail_count

      # 4) Destroying an unreviewed MistakeRecord automatically cleans up its empty L2 bucket
      #    (MistakeReviewEvent is strictly append-only and cannot be deleted).
      ephemeral_mistake = MistakeRecord.create!(
        campus: fixture[:campus],
        student: student,
        recorded_date: today,
        grade: 4,
        subject: "数学",
        question_summary: "小数加减法小数点未对齐",
        knowledge_tags: [ "4年级数学", "小数加减法" ],
        cause_diagnosis: "数位对齐疏忽",
        status: MistakeRecord::STATUS_PENDING,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor],
        updated_by_user: fixture[:tutor]
      )
      assert_not_nil StudentKnowledgeSnapshot.find_by(student: student, subject: "数学", knowledge_code: "MATH:小数加减法")
      ephemeral_mistake.destroy!
      assert_nil StudentKnowledgeSnapshot.find_by(student: student, subject: "数学", knowledge_code: "MATH:小数加减法")
    end
  end

  test "shallow pass-throughs are deleted, StateMachine preserves manual reopening while guarding reviews, and settlement scopes L2 SQL by subject" do
    assert_not Mistakes::ReviewQueueService.respond_to?(:settle_practice_sheet!)
    assert_not Mistakes::ReviewQueueService.respond_to?(:record_manual_review!)

    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 30) do
      fixture = setup_l2_fixture(today: today)
      student = fixture[:student]

      # Untouched English mistake (must NEVER be scanned during Math settlement L2 rebuild)
      MistakeRecord.create!(
        campus: fixture[:campus],
        student: student,
        recorded_date: today - 4.days,
        grade: 4,
        subject: "英语",
        question_summary: "一般现在时三单漏 s",
        knowledge_tags: [ "4年级英语", "一般现在时" ],
        cause_diagnosis: "动词变形遗漏",
        status: MistakeRecord::STATUS_PENDING,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor],
        updated_by_user: fixture[:tutor]
      )

      # Two Math mistakes at Stage 1 & Stage 4 (mastered)
      m_math = MistakeRecord.create!(
        campus: fixture[:campus],
        student: student,
        recorded_date: today - 3.days,
        grade: 4,
        subject: "数学",
        question_summary: "长方形周长漏乘 2",
        knowledge_tags: [ "4年级数学", "周长计算" ],
        cause_diagnosis: "公式记忆偏差",
        status: MistakeRecord::STATUS_CORRECTED,
        review_stage: MistakeRecord::REVIEW_STAGE_DAY_3,
        next_review_on: today,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor],
        updated_by_user: fixture[:tutor]
      )
      m_reopen = MistakeRecord.create!(
        campus: fixture[:campus],
        student: student,
        recorded_date: today - 10.days,
        grade: 4,
        subject: "数学",
        question_summary: "除法竖式试商偏小",
        knowledge_tags: [ "4年级数学", "竖式除法" ],
        cause_diagnosis: "试商估算不准",
        status: MistakeRecord::STATUS_MASTERED,
        review_stage: MistakeRecord::REVIEW_STAGE_MASTERED,
        next_review_on: nil,
        mastery_evidence_count: 3,
        status_updated_at: Time.current,
        status_updated_by_user: fixture[:tutor],
        source: MistakeRecord::SOURCE_MANUAL,
        created_by_user: fixture[:tutor],
        updated_by_user: fixture[:tutor]
      )

      # Review endpoint blocks mastered record; Mistake Book status PATCH preserves reopening
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m_reopen.id}/review",
        params: { outcome: "passed", review_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "mistake_not_in_review_queue", json_body["code"]

      patch "/api/v1/staff/students/#{student.id}/mistakes/#{m_reopen.id}/status",
        params: { status: MistakeRecord::STATUS_PENDING },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :ok
      assert_equal MistakeRecord::STATUS_PENDING, m_reopen.reload.status
      assert_equal MistakeRecord::REVIEW_STAGE_UNSCHEDULED, m_reopen.review_stage

      # Build a ready PracticeSheet for m_math
      post "/api/v1/staff/students/#{student.id}/practice_sheets",
        params: { mistake_ids: [ m_math.id ], question_count: 5, practice_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :created
      sheet_id = json_body.dig("practice_sheet", "id")

      # Capture SQL queries and bound values emitted inside LearningMemoryService.sync_snapshot_buckets! during settlement
      rebuild_queries = []
      callback = ->(_name, _start, _finish, _id, payload) do
        sql = payload[:sql].to_s
        next unless sql.include?("FROM \"mistake_records\"") && sql.include?("recorded_date")

        rebuild_queries << { sql: sql, binds: Array(payload[:type_casted_binds]) }
      end

      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/settle_reviews",
          params: {
            failed_mistake_ids: [],
            idempotency_key: "coalesce-subject-sql-check",
            review_date: today.iso8601
          },
          headers: auth_headers(fixture[:tutor_token]),
          as: :json
      end
      assert_response :ok

      # Coalesced once for Math, and SQL restricted strictly to subject = '数学' (never full history)
      assert_equal 1, rebuild_queries.size
      assert_includes rebuild_queries.first[:sql], "subject"
      assert_includes rebuild_queries.first[:binds], "数学"
      assert_not_includes rebuild_queries.first[:binds], "英语"

      # Snapshot reflects BOTH stage 2 transition AND newly created L1 MistakeReviewEvent
      math_snap = StudentKnowledgeSnapshot.find_by!(student: student, subject: "数学", knowledge_code: "MATH:周长计算")
      assert_equal 1, math_snap.review_pass_count
      assert_equal 0, math_snap.review_fail_count
      assert_equal 1, json_body.dig("summary", "passed_count")
    end
  end

  private

  def setup_l2_fixture(today: Date.current)
    campus = Campus.create!(name: "成华实训校区", address: "成华大道8号", contact_phone: "028-83334444", status: "open")
    school_class = SchoolClass.create!(campus: campus, school_name: "成华实验小学", grade: 4, class_number: 1)
    care_group = CareGroup.create!(campus: campus, name: "四年级致远组")

    tutor = User.create!(phone_number: "13800195001", display_name: "林老师", wechat_openid: "openid_tu_l2")
    tutor.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor, campus: campus, care_group: care_group, tutor_name: "林老师", phone_number: tutor.phone_number, active: true)
    care_group.update!(lead_tutor_user: tutor)

    student = Student.create!(
      campus: campus,
      school_class: school_class,
      care_group: care_group,
      full_name: "孙梓航",
      nickname: "梓航",
      grade: 4,
      care_expires_on: today + 30.days,
      lifecycle_status: Student::IN_CARE
    )

    {
      campus: campus,
      tutor: tutor,
      student: student,
      tutor_token: login_as_phone(tutor.phone_number)
    }
  end
end
