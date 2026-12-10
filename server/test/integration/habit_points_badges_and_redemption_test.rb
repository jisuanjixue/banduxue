require "test_helper"

class HabitPointsBadgesAndRedemptionTest < ActionDispatch::IntegrationTest
  test "manager can create, update, toggle active, and delete campus habit point rules and honor badges with content moderation and strict role enforcement" do
    fixture = setup_incentives_fixture
    campus_id = fixture[:campus_a].id

    # 1) Create, list, update, toggle, and delete HabitPointRule
    post "/api/v1/manager/campuses/#{campus_id}/habit_point_rules",
      params: { label: "高效按时完成作业", points: 5, position: 1 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :created
    rule_id = json_body.dig("habit_point_rule", "id")
    assert_equal "高效按时完成作业", json_body.dig("habit_point_rule", "label")
    assert_equal 5, json_body.dig("habit_point_rule", "points")
    assert_equal true, json_body.dig("habit_point_rule", "active")

    # Unsafe text rejected before persisting
    assert_no_difference "HabitPointRule.count" do
      post "/api/v1/manager/campuses/#{campus_id}/habit_point_rules",
        params: { label: "违规代写保过广告加分", points: 5 },
        headers: auth_headers(fixture[:manager_token]),
        as: :json
    end
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    patch "/api/v1/manager/campuses/#{campus_id}/habit_point_rules/#{rule_id}",
      params: { points: 6, active: false },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    assert_equal 6, json_body.dig("habit_point_rule", "points")
    assert_equal false, json_body.dig("habit_point_rule", "active")

    post "/api/v1/manager/campuses/#{campus_id}/habit_point_rules",
      params: { label: "临时测试规则", points: 2 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :created
    temp_rule_id = json_body.dig("habit_point_rule", "id")

    delete "/api/v1/manager/campuses/#{campus_id}/habit_point_rules/#{temp_rule_id}",
      headers: auth_headers(fixture[:manager_token])
    assert_response :ok

    get "/api/v1/manager/campuses/#{campus_id}/habit_point_rules",
      headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    assert_equal [ rule_id ], json_body["habit_point_rules"].map { |r| r["id"] }

    # 2) Create, list, update, toggle, and delete HonorBadge
    post "/api/v1/manager/campuses/#{campus_id}/honor_badges",
      params: { name: "高效专注小达人", icon_key: "sparkles", required_total_points: 10, description: "累计获得 10 习惯积分" },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :created
    badge_id = json_body.dig("honor_badge", "id")
    assert_equal "高效专注小达人", json_body.dig("honor_badge", "name")
    assert_equal "sparkles", json_body.dig("honor_badge", "icon_key")
    assert_equal 10, json_body.dig("honor_badge", "required_total_points")
    assert_equal true, json_body.dig("honor_badge", "active")

    patch "/api/v1/manager/campuses/#{campus_id}/honor_badges/#{badge_id}",
      params: { required_total_points: 12, active: false },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    assert_equal 12, json_body.dig("honor_badge", "required_total_points")
    assert_equal false, json_body.dig("honor_badge", "active")

    post "/api/v1/manager/campuses/#{campus_id}/honor_badges",
      params: { name: "临时测试勋章", icon_key: "award", required_total_points: 20 },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :created
    temp_badge_id = json_body.dig("honor_badge", "id")

    delete "/api/v1/manager/campuses/#{campus_id}/honor_badges/#{temp_badge_id}",
      headers: auth_headers(fixture[:manager_token])
    assert_response :ok

    get "/api/v1/manager/campuses/#{campus_id}/honor_badges",
      headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    assert_equal [ badge_id ], json_body["honor_badges"].map { |b| b["id"] }

    # 3) Non-manager roles (Tutor & Parent) strictly forbidden
    post "/api/v1/manager/campuses/#{campus_id}/habit_point_rules",
      params: { label: "老师越权规则", points: 3 },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :forbidden
    assert_equal "forbidden_role", json_body["code"]

    get "/api/v1/manager/campuses/#{campus_id}/honor_badges",
      headers: auth_headers(fixture[:mom_token])
    assert_response :forbidden
    assert_equal "forbidden_role", json_body["code"]
  end

  test "selecting habit rules on a DailyReport awards zero points before confirm_send, awards atomically with auto badge unlock on confirm_send, and prevents duplicate awards" do
    fixture = setup_incentives_fixture
    today = Date.current.iso8601
    stu = fixture[:stu_grade3]

    r1 = fixture[:campus_a].habit_point_rules.create!(label: "高效按时完成", points: 5, position: 1, active: true)
    r2 = fixture[:campus_a].habit_point_rules.create!(label: "书写工整", points: 3, position: 2, active: true)
    r_inactive = fixture[:campus_a].habit_point_rules.create!(label: "已停用标签", points: 10, position: 3, active: false)
    r_other = fixture[:campus_b].habit_point_rules.create!(label: "分校标签", points: 4, position: 1, active: true)

    b1 = fixture[:campus_a].honor_badges.create!(name: "高效专注小达人", icon_key: "sparkles", required_total_points: 8)
    b2 = fixture[:campus_a].honor_badges.create!(name: "自律晚托小榜样", icon_key: "award", required_total_points: 20)

    # 1) Staff daily report workspace lists ONLY active Campus A habit rules
    get "/api/v1/staff/students/#{stu.id}/daily_report",
      params: { date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal [ r1.id, r2.id ], json_body["available_habit_rules"].map { |r| r["id"] }

    # 2) Saving draft with habit_rule_ids persists selection but awards ZERO points/badges before confirm_send
    patch "/api/v1/staff/students/#{stu.id}/daily_report",
      params: {
        report_date: today,
        ai_highlight: "今日专注完成作业，字迹工整！",
        ai_detail: "数学竖式全对，语文听写一次过关。",
        ai_advice: "回家多鼓励学员自主整理书包。",
        habit_rule_ids: [ r1.id, r2.id ]
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal [ r1.id, r2.id ], json_body.dig("daily_report", "selected_habit_rule_ids")
    assert_equal 0, stu.reload.habit_points_balance
    assert_equal 0, stu.habit_points_total_earned
    assert_equal 0, HabitPointLedger.count
    assert_equal 0, StudentBadge.count

    # 3) Inactive or cross-campus rule IDs are rejected atomically without sending report or awarding points
    [ r_inactive.id, r_other.id ].each do |bad_rule_id|
      assert_no_difference [ "HabitPointLedger.count", "StudentBadge.count" ] do
        post "/api/v1/staff/students/#{stu.id}/daily_report/confirm_send",
          params: { report_date: today, habit_rule_ids: [ bad_rule_id ] },
          headers: auth_headers(fixture[:tutor_a_token]),
          as: :json
      end
      assert_response :unprocessable_entity
      assert_equal "invalid_habit_rule", json_body["code"]
      assert_equal 0, stu.reload.habit_points_balance
    end

    # 4) Confirm send atomically awards +8 points (5+3), records ledger, and unlocks b1 (threshold 8) with today's date
    post "/api/v1/staff/students/#{stu.id}/daily_report/confirm_send",
      params: { report_date: today, habit_rule_ids: [ r1.id, r2.id ] },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "sent", json_body.dig("daily_report", "status")
    assert_equal 8, json_body.dig("daily_report", "awarded_habit_points")
    assert_equal 2, json_body.dig("daily_report", "awarded_habit_rules").size
    assert_equal 8, json_body.dig("habit_award", "awarded_points")
    assert_equal 8, json_body.dig("habit_award", "balance_after")
    assert_equal 8, json_body.dig("habit_award", "total_earned_after")
    assert_equal [ b1.id ], json_body.dig("habit_award", "newly_unlocked_badges").map { |b| b["honor_badge_id"] }
    assert_equal today, json_body.dig("habit_award", "newly_unlocked_badges", 0, "unlocked_on")

    stu.reload
    assert_equal 8, stu.habit_points_balance
    assert_equal 8, stu.habit_points_total_earned
    assert_equal 1, stu.student_badges.count
    assert_not stu.student_badges.exists?(honor_badge_id: b2.id)

    # 5) Duplicate confirm_send on the same DailyReport is blocked with zero duplicate points
    assert_no_difference [ "HabitPointLedger.count", "StudentBadge.count" ] do
      post "/api/v1/staff/students/#{stu.id}/daily_report/confirm_send",
        params: { report_date: today, habit_rule_ids: [ r1.id ] },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
    end
    assert_response :unprocessable_entity
    assert_equal "report_already_sent", json_body["code"]
    assert_equal 8, stu.reload.habit_points_balance
  end

  test "staff offline redemption enforces balance limit without revoking unlocked badges, and parent view shows balance, ledgers, and badge wall for in_care and expired students" do
    fixture = setup_incentives_fixture
    stu = fixture[:stu_grade3]
    today = Date.current
    yesterday = today - 1.day

    r1 = fixture[:campus_a].habit_point_rules.create!(label: "高效按时完成", points: 5, position: 1, active: true)
    r2 = fixture[:campus_a].habit_point_rules.create!(label: "书写工整", points: 3, position: 2, active: true)
    b1 = fixture[:campus_a].honor_badges.create!(name: "高效专注小达人", icon_key: "sparkles", required_total_points: 8)
    b2 = fixture[:campus_a].honor_badges.create!(name: "卷面书法进步星", icon_key: "bookOpen", required_total_points: 15)

    # Award +8 on yesterday's report and +5 on today's report => balance 13, total_earned 13 (b1 unlocked, b2 needs 2)
    post "/api/v1/staff/students/#{stu.id}/daily_report/confirm_send",
      params: {
        report_date: yesterday.iso8601,
        ai_highlight: "昨日专注度高",
        ai_detail: "作业全部完成",
        habit_rule_ids: [ r1.id, r2.id ]
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    post "/api/v1/staff/students/#{stu.id}/daily_report/confirm_send",
      params: {
        report_date: today.iso8601,
        ai_highlight: "今日高效完成",
        ai_detail: "按时订正错题",
        habit_rule_ids: [ r1.id ]
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok

    # 1) Staff habit_points show returns balance, total_earned, ledgers, and badge wall
    get "/api/v1/staff/students/#{stu.id}/habit_points",
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal 13, json_body["balance"]
    assert_equal 13, json_body["total_earned"]
    assert_equal 2, json_body["ledgers"].size
    assert_equal 2, json_body["badges"].size

    # 2) Over-balance redemption & unsafe reward name rejected without changing balance or ledgers
    assert_no_difference "HabitPointLedger.count" do
      post "/api/v1/staff/students/#{stu.id}/habit_points/redeem",
        params: { points: 14, reward_name: "文具盲盒" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
    end
    assert_response :unprocessable_entity
    assert_equal "insufficient_habit_points", json_body["code"]
    assert_equal 13, stu.reload.habit_points_balance

    assert_no_difference "HabitPointLedger.count" do
      post "/api/v1/staff/students/#{stu.id}/habit_points/redeem",
        params: { points: 5, reward_name: "违规代写保过奖品" },
        headers: auth_headers(fixture[:tutor_a_token]),
        as: :json
    end
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # 3) Valid offline redemption deducts balance (13 -> 3) while preserving total_earned (13) & unlocked badge b1
    post "/api/v1/staff/students/#{stu.id}/habit_points/redeem",
      params: { points: 10, reward_name: "晨光太空人修正带礼盒" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :created
    assert_equal 3, json_body["balance"]
    assert_equal 13, json_body["total_earned"]
    assert_equal(-10, json_body.dig("ledger", "points_delta"))
    assert_equal 3, json_body.dig("ledger", "balance_after")
    assert_equal "晨光太空人修正带礼盒", json_body.dig("ledger", "reward_name")

    # 4) Cross-campus Tutor B & Parent are blocked from staff endpoints
    post "/api/v1/staff/students/#{stu.id}/habit_points/redeem",
      params: { points: 1, reward_name: "铅笔" },
      headers: auth_headers(fixture[:tutor_b_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    post "/api/v1/staff/students/#{stu.id}/habit_points/redeem",
      params: { points: 1, reward_name: "铅笔" },
      headers: auth_headers(fixture[:mom_token]),
      as: :json
    assert_response :forbidden
    assert_equal "forbidden_role", json_body["code"]

    # 5) Bound parent views balance, ledgers, and badge wall (b1 still unlocked; b2 still needs only 2 points)
    get "/api/v1/parent/students/#{stu.id}/habit_points",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_nil json_body["readonly_expired_notice"]
    assert_equal 3, json_body["balance"]
    assert_equal 13, json_body["total_earned"]
    assert_equal [ -10, 5, 8 ], json_body["ledgers"].map { |l| l["points_delta"] }

    b1_view = json_body["badges"].find { |b| b["honor_badge_id"] == b1.id }
    b2_view = json_body["badges"].find { |b| b["honor_badge_id"] == b2.id }
    assert_equal true, b1_view["unlocked"]
    assert_equal today.iso8601, b1_view["unlocked_on"]
    assert_equal false, b2_view["unlocked"]
    assert_equal 2, b2_view["remaining_points"]

    # Unrelated parent is strictly blocked
    get "/api/v1/parent/students/#{stu.id}/habit_points",
      headers: auth_headers(fixture[:other_parent_token])
    assert_response :forbidden
    assert_equal "student_access_denied", json_body["code"]

    # 6) Expired student keeps full read-only parent habit points & badge wall access with warm renewal notice
    stu.update!(care_expires_on: today - 2.days)
    get "/api/v1/parent/students/#{stu.id}/habit_points",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 3, json_body["balance"]
    assert_equal 3, json_body["ledgers"].size
    assert_equal "温情留存只读模式", json_body.dig("readonly_expired_notice", "title")
    assert_equal "南门总校", json_body.dig("readonly_expired_notice", "campus_name")
  end

  private

  def setup_incentives_fixture
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800008800")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800008809")

    class_g3 = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    group_a = campus_a.care_groups.create!(name: "综合辅导组", grade_band_description: "1-6年级")
    group_b = campus_b.care_groups.create!(name: "分校晚托组", grade_band_description: "1-6年级")

    manager = User.create!(phone_number: "13800009310", display_name: "王店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800009311", care_group: group_a
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800009312", care_group: group_b
    )

    stu_grade3 = Student.create!(
      campus: campus_a, school_class: class_g3, care_group: group_a,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 20.days
    )

    mom = User.create!(phone_number: "13800009321", display_name: "乐乐妈妈")
    mom.user_roles.create!(role: User::PARENT, active: true)
    other_parent = User.create!(phone_number: "13800009322", display_name: "无关家长")
    other_parent.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_grade3, user: mom, relation_label: "妈妈", is_primary: true)

    {
      campus_a: campus_a,
      campus_b: campus_b,
      stu_grade3: stu_grade3,
      manager_token: login_as_phone("13800009310"),
      tutor_a_token: login_as_phone("13800009311"),
      tutor_b_token: login_as_phone("13800009312"),
      mom_token: login_as_phone("13800009321"),
      other_parent_token: login_as_phone("13800009322")
    }
  end
end
