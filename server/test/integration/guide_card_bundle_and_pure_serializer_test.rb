require "test_helper"

# Integration tests verifying Candidate 3 (Mistakes::GuideCardBundle + Zero-SQL parent_report):
# 1) DailyReport & PracticeSheet enforce identical strict target-set validation on inline guide edits
# 2) DailyReports::Serializers.parent_report executes 0 SQL queries when rendering sent reports
# 3) Parent daily_overview & daily_reports endpoints inject accurate precomputed published counts
class GuideCardBundleAndPureSerializerTest < ActionDispatch::IntegrationTest
  test "daily_report and practice_sheet enforce strict target validation against out-of-scope guide_card_edits" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 0) do
      fixture = setup_bundle_fixture(today: today)
      student = fixture[:student]

      # Today's mistake + historical mistake from 5 days ago
      today_mistake_id = create_mistake!(
        student: student,
        token: fixture[:tutor_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "竖式除法" ],
        question_summary: "84 ÷ 4 漏写商十位",
        cause_diagnosis: "对齐步骤漏位",
        recorded_date: today
      )
      old_mistake_id = create_mistake!(
        student: student,
        token: fixture[:tutor_token],
        subject: "语文",
        knowledge_tags: [ "3年级语文", "近义词辨析" ],
        question_summary: "选词填空混淆",
        cause_diagnosis: "审题跳行",
        recorded_date: today - 5.days
      )

      [ today_mistake_id, old_mistake_id ].each do |mid|
        post "/api/v1/staff/students/#{student.id}/mistakes/#{mid}/guide_card",
          headers: auth_headers(fixture[:tutor_token]),
          as: :json
        assert_response :created
      end

      # Generate DailyReport AI draft
      post "/api/v1/staff/students/#{student.id}/daily_report/generate",
        params: { report_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :ok

      # 1) DailyReport explicit empty selection MUST reject inline edits (no silent union bypass!)
      post "/api/v1/staff/students/#{student.id}/daily_report/confirm_send",
        params: {
          report_date: today.iso8601,
          ai_highlight: "今日完成竖式订正。",
          ai_detail: "专注度较好。",
          guide_card_mistake_ids: [],
          guide_card_edits: [
            { mistake_record_id: today_mistake_id, step1_focus: "试图绕过空选择放行" }
          ]
        },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "invalid_mistake_selection", json_body["code"]
      assert_equal DailyReport::STATUS_READY_FOR_REVIEW, DailyReport.find_by!(student: student, report_date: today).status
      assert_equal MistakeGuideCard::STATUS_DRAFT, MistakeGuideCard.find_by!(mistake_record_id: today_mistake_id).status

      # 2) DailyReport default selection MUST reject edits targeting unrelated historical mistake
      post "/api/v1/staff/students/#{student.id}/daily_report/confirm_send",
        params: {
          report_date: today.iso8601,
          ai_highlight: "今日完成竖式订正。",
          ai_detail: "专注度较好。",
          guide_card_edits: [
            { mistake_record_id: old_mistake_id, step1_focus: "越界编辑五天前旧错题卡" }
          ]
        },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "invalid_mistake_selection", json_body["code"]
      assert_equal MistakeGuideCard::STATUS_DRAFT, MistakeGuideCard.find_by!(mistake_record_id: old_mistake_id).status

      # 3) DailyReport valid inline edit for today's linked mistake succeeds & publishes only today's card
      post "/api/v1/staff/students/#{student.id}/daily_report/confirm_send",
        params: {
          report_date: today.iso8601,
          ai_highlight: "今日完成竖式订正。",
          ai_detail: "专注度较好。",
          guide_card_edits: [
            { mistake_record_id: today_mistake_id, step1_focus: "第一步：先看十位 8 除以 4 得几。" }
          ]
        },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :ok
      assert_equal 1, json_body["published_guide_card_count"]
      assert_equal MistakeGuideCard::STATUS_PUBLISHED, MistakeGuideCard.find_by!(mistake_record_id: today_mistake_id).status
      assert_equal MistakeGuideCard::STATUS_DRAFT, MistakeGuideCard.find_by!(mistake_record_id: old_mistake_id).status

      # 4) PracticeSheet strict parity: out-of-sheet mistake or excluded edit rejected with invalid_mistake_selection
      post "/api/v1/staff/students/#{student.id}/practice_sheets",
        params: { mistake_ids: [ old_mistake_id ], question_count: 3, practice_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :created
      sheet_id = json_body.dig("practice_sheet", "id")

      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/confirm_publish",
        params: {
          guide_card_edits: [
            { mistake_record_id: today_mistake_id, step1_focus: "试图修改未入卷错题" }
          ]
        },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "invalid_mistake_selection", json_body["code"]

      post "/api/v1/staff/students/#{student.id}/practice_sheets/#{sheet_id}/confirm_publish",
        params: {
          guide_card_mistake_ids: [],
          guide_card_edits: [
            { mistake_record_id: old_mistake_id, step1_focus: "显式空列表下禁止偷改" }
          ]
        },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :unprocessable_entity
      assert_equal "invalid_mistake_selection", json_body["code"]
    end
  end

  test "DailyReports::Serializers.parent_report runs zero SQL queries and parent views surface precomputed counts" do
    today = Date.new(2026, 12, 17)
    travel_to today.in_time_zone.change(hour: 19, min: 30) do
      fixture = setup_bundle_fixture(today: today)
      student = fixture[:student]

      m1_id = create_mistake!(
        student: student,
        token: fixture[:tutor_token],
        subject: "数学",
        knowledge_tags: [ "3年级数学", "长方形周长" ],
        question_summary: "周长公式漏乘 2",
        cause_diagnosis: "公式记忆偏差",
        recorded_date: today
      )
      post "/api/v1/staff/students/#{student.id}/mistakes/#{m1_id}/guide_card",
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :created

      post "/api/v1/staff/students/#{student.id}/daily_report/generate",
        params: { report_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :ok

      post "/api/v1/staff/students/#{student.id}/daily_report/confirm_send",
        params: { report_date: today.iso8601 },
        headers: auth_headers(fixture[:tutor_token]),
        as: :json
      assert_response :ok
      report_id = json_body.dig("daily_report", "id")

      # Preload report with standard engagement associations, then assert ZERO SQL during serialization
      preloaded = DailyReport.with_engagement_associations.find(report_id)
      executed_sql = []
      callback = ->(_name, _start, _finish, _id, payload) do
        return if payload[:name] == "SCHEMA"
        return if payload[:sql].to_s.match?(/\A(?:BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE)/i)

        executed_sql << payload[:sql]
      end

      serialized = nil
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        serialized = DailyReports::Serializers.parent_report(
          preloaded,
          can_edit_next_day_note: true,
          published_guide_card_count: 1
        )
      end

      assert_empty executed_sql, "Expected zero SQL queries inside parent_report serializer, got: #{executed_sql.inspect}"
      assert_equal 1, serialized[:published_guide_card_count]

      # Verify parent HTTP endpoints surface the precomputed count accurately
      get "/api/v1/parent/students/#{student.id}/daily_overview",
        params: { date: today.iso8601 },
        headers: auth_headers(fixture[:parent_token])
      assert_response :ok
      assert_equal 1, json_body.dig("report", "published_guide_card_count")

      get "/api/v1/parent/students/#{student.id}/daily_reports/#{report_id}",
        headers: auth_headers(fixture[:parent_token])
      assert_response :ok
      assert_equal 1, json_body.dig("report", "published_guide_card_count")
    end
  end

  private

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

  def setup_bundle_fixture(today: Date.current)
    campus = Campus.create!(name: "武侯实训校区", address: "武侯大道18号", contact_phone: "028-81234567", status: "open")
    school_class = SchoolClass.create!(campus: campus, school_name: "武侯实验小学", grade: 3, class_number: 2)
    care_group = CareGroup.create!(campus: campus, name: "三年级笃行组")

    tutor = User.create!(phone_number: "13800190001", display_name: "陈老师", wechat_openid: "openid_tu_bd")
    tutor.user_roles.create!(role: User::TUTOR, active: true)
    TutorAssignment.create!(user: tutor, campus: campus, care_group: care_group, tutor_name: "陈老师", phone_number: tutor.phone_number, active: true)
    care_group.update!(lead_tutor_user: tutor)

    student = Student.create!(
      campus: campus,
      school_class: school_class,
      care_group: care_group,
      full_name: "刘子涵",
      nickname: "涵涵",
      grade: 3,
      care_expires_on: today + 30.days,
      lifecycle_status: Student::IN_CARE
    )

    parent = User.create!(phone_number: "13800190011", display_name: "涵涵妈妈", wechat_openid: "openid_pa_bd")
    parent.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(user: parent, student: student, relation_label: "妈妈", is_primary: true)

    {
      campus: campus,
      care_group: care_group,
      student: student,
      tutor_token: login_as_phone(tutor.phone_number),
      parent_token: login_as_phone(parent.phone_number)
    }
  end
end
