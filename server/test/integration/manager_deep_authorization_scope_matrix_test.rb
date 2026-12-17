require "test_helper"

# Integration matrix verifying Candidate 1 (Access::Scope deep authorization module)
# across all 10 Manager controllers, acquisition TrialPass/GuestLead isolation, and
# cross-campus referral conversion rules locked under ADR-0008.
class ManagerDeepAuthorizationScopeMatrixTest < ActionDispatch::IntegrationTest
  test "scoped managers isolate TrialPasses and convert cross-campus referrals for their own campus only" do
    fixture = setup_matrix_fixture

    # 1) Campus-A Manager only sees Campus-A TrialPasses and Campus-A summary counts
    get "/api/v1/manager/trial_passes",
      headers: auth_headers(fixture[:mgr_a_token]),
      as: :json
    assert_response :ok
    assert_equal [ fixture[:pass_a].id ], json_body["trial_passes"].map { |p| p["id"] }
    assert_equal 1, json_body.dig("summary", "total_count")

    # Explicit campus_id filter for another campus is rejected with 403 campus_access_denied
    get "/api/v1/manager/trial_passes",
      params: { campus_id: fixture[:campus_b].id },
      headers: auth_headers(fixture[:mgr_a_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    # 2) Campus-A Manager cannot redeem, redeem_by_code, or convert Campus-B TrialPasses
    post "/api/v1/manager/trial_passes/#{fixture[:pass_b_cross].id}/redeem",
      headers: auth_headers(fixture[:mgr_a_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    post "/api/v1/manager/trial_passes/redeem_by_code",
      params: { code: fixture[:pass_b_cross].code },
      headers: auth_headers(fixture[:mgr_a_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    post "/api/v1/manager/trial_passes/#{fixture[:pass_b_cross].id}/convert",
      params: { reward_extend_days: 7, reward_habit_points: 10 },
      headers: auth_headers(fixture[:mgr_a_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]
    assert fixture[:pass_b_cross].reload.issued?

    # 3) Brand Owner sees all campuses' TrialPasses
    get "/api/v1/manager/trial_passes",
      headers: auth_headers(fixture[:brand_owner_token]),
      as: :json
    assert_response :ok
    assert_equal 2, json_body.dig("summary", "total_count")
    assert_equal [ fixture[:pass_a].id, fixture[:pass_b_cross].id ].sort,
      json_body["trial_passes"].map { |p| p["id"] }.sort

    # 4) Cross-campus referral conversion (Q2=A):
    # Campus-B Manager redeems and converts a Campus-B TrialPass referred by a Campus-A Student;
    # the referrer Student in Campus-A receives the care extension & habit points atomically,
    # while Campus-B Manager remains blocked from viewing Campus-A students.
    referrer_expiry_before = fixture[:student_a].care_expires_on
    post "/api/v1/manager/trial_passes/#{fixture[:pass_b_cross].id}/redeem",
      headers: auth_headers(fixture[:mgr_b_token]),
      as: :json
    assert_response :ok
    assert_equal TrialPass::STATUS_REDEEMED, json_body.dig("trial_pass", "status")

    post "/api/v1/manager/trial_passes/#{fixture[:pass_b_cross].id}/convert",
      params: { reward_extend_days: 7, reward_habit_points: 15 },
      headers: auth_headers(fixture[:mgr_b_token]),
      as: :json
    assert_response :ok
    assert_equal TrialPass::STATUS_CONVERTED, json_body.dig("trial_pass", "status")
    assert_equal referrer_expiry_before + 7.days, fixture[:student_a].reload.care_expires_on
    assert_equal 15, fixture[:student_a].habit_point_ledgers.sum(:points_delta)

    get "/api/v1/manager/students",
      params: { campus_id: fixture[:campus_a].id },
      headers: auth_headers(fixture[:mgr_b_token]),
      as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]
  end

  test "scoped managers see only referred-from-campus or campus-trial-pass GuestLeads and unassigned organic leads belong to brand owner" do
    fixture = setup_matrix_fixture

    # Campus-A Manager sees: lead_a_ref (referred from A) + lead_cross (referred from A, TrialPass at B)
    # Must NOT see lead_b_ref or lead_organic_unassigned
    get "/api/v1/manager/guest_leads",
      headers: auth_headers(fixture[:mgr_a_token]),
      as: :json
    assert_response :ok
    assert_equal [ fixture[:lead_a_ref].id, fixture[:lead_cross].id ].sort,
      json_body["guest_leads"].map { |l| l["id"] }.sort
    assert_equal 2, json_body.dig("summary", "total_leads_count")

    # Campus-B Manager sees: lead_b_ref (referred from B) + lead_cross (TrialPass at B)
    # Must NOT see lead_a_ref or lead_organic_unassigned
    get "/api/v1/manager/guest_leads",
      headers: auth_headers(fixture[:mgr_b_token]),
      as: :json
    assert_response :ok
    assert_equal [ fixture[:lead_b_ref].id, fixture[:lead_cross].id ].sort,
      json_body["guest_leads"].map { |l| l["id"] }.sort
    assert_equal 2, json_body.dig("summary", "total_leads_count")

    # Brand Owner sees all 4 leads including unassigned organic lead
    get "/api/v1/manager/guest_leads",
      headers: auth_headers(fixture[:brand_owner_token]),
      as: :json
    assert_response :ok
    assert_equal 4, json_body.dig("summary", "total_leads_count")
    assert_includes json_body["guest_leads"].map { |l| l["id"] }, fixture[:lead_organic].id
  end

  test "cross-campus access matrix returns 403 campus_access_denied across all remaining Manager controllers and query filters" do
    fixture = setup_matrix_fixture
    mgr_a_headers = auth_headers(fixture[:mgr_a_token])
    campus_a = fixture[:campus_a]
    campus_b = fixture[:campus_b]
    group_b = fixture[:group_b]
    class_b = fixture[:class_b]

    # CampusesController
    patch "/api/v1/manager/campuses/#{campus_b.id}",
      params: { name: "越权改名" },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    # CareGroupsController
    get "/api/v1/manager/campuses/#{campus_b.id}/care_groups", headers: mgr_a_headers, as: :json
    assert_forbidden_campus!

    post "/api/v1/manager/campuses/#{campus_b.id}/care_groups",
      params: { name: "越权晚托组" },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    patch "/api/v1/manager/care_groups/#{group_b.id}",
      params: { name: "越权改组名" },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    # SchoolClassesController
    get "/api/v1/manager/campuses/#{campus_b.id}/school_classes", headers: mgr_a_headers, as: :json
    assert_forbidden_campus!

    post "/api/v1/manager/campuses/#{campus_b.id}/school_classes",
      params: { school_name: "越权小学", grade: 3, class_number: 9 },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    patch "/api/v1/manager/school_classes/#{class_b.id}",
      params: { school_name: "越权改校名" },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    # TutorAssignmentsController (including cross-campus care_group_id checks on create & update)
    get "/api/v1/manager/tutor_assignments",
      params: { campus_id: campus_b.id },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    post "/api/v1/manager/tutor_assignments",
      params: {
        campus_id: campus_a.id,
        care_group_id: group_b.id,
        tutor_name: "跨校混挂老师",
        phone_number: "13800179999"
      },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    patch "/api/v1/manager/tutor_assignments/#{fixture[:tutor_assignment_b].id}",
      params: { tutor_name: "越权改老师" },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    patch "/api/v1/manager/tutor_assignments/#{fixture[:tutor_assignment_a].id}",
      params: { care_group_id: group_b.id },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    # HabitPointRulesController & HonorBadgesController
    get "/api/v1/manager/campuses/#{campus_b.id}/habit_point_rules", headers: mgr_a_headers, as: :json
    assert_forbidden_campus!

    post "/api/v1/manager/campuses/#{campus_b.id}/habit_point_rules",
      params: { label: "越权规则", points: 2 },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    get "/api/v1/manager/campuses/#{campus_b.id}/honor_badges", headers: mgr_a_headers, as: :json
    assert_forbidden_campus!

    post "/api/v1/manager/campuses/#{campus_b.id}/honor_badges",
      params: { name: "越权勋章", required_total_points: 10 },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    # StudentsController & Students::ManagerIndexQuery
    get "/api/v1/manager/students",
      params: { care_group_id: group_b.id },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    get "/api/v1/manager/students",
      params: { school_class_id: class_b.id },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    post "/api/v1/manager/students",
      params: {
        campus_id: campus_a.id,
        care_group_id: group_b.id,
        school_class_id: fixture[:class_a].id,
        full_name: "跨组学员",
        nickname: "小跨",
        grade: 3,
        care_expires_on: (Date.current + 30.days).iso8601
      },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!

    # SupervisionDashboardsController
    get "/api/v1/manager/supervision_dashboard",
      params: { care_group_id: group_b.id },
      headers: mgr_a_headers,
      as: :json
    assert_forbidden_campus!
  end

  private

  def assert_forbidden_campus!
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]
  end

  def setup_matrix_fixture
    today = Date.current
    campus_a = Campus.create!(name: "锦江总校", address: "锦江路1号", contact_phone: "028-80001111", status: "open")
    campus_b = Campus.create!(name: "高新分校", address: "高新路2号", contact_phone: "028-80002222", status: "open")

    class_a = SchoolClass.create!(campus: campus_a, school_name: "锦江实验小学", grade: 3, class_number: 1)
    class_b = SchoolClass.create!(campus: campus_b, school_name: "高新实验小学", grade: 3, class_number: 2)

    group_a = CareGroup.create!(campus: campus_a, name: "锦江三年级组")
    group_b = CareGroup.create!(campus: campus_b, name: "高新三年级组")

    brand_owner = User.create!(phone_number: "13800170001", display_name: "品牌负责人", wechat_openid: "openid_bo_mx")
    brand_owner.user_roles.create!(role: User::MANAGER, active: true)

    mgr_a = User.create!(phone_number: "13800170002", display_name: "锦江店长", wechat_openid: "openid_ma_mx")
    mgr_a.user_roles.create!(role: User::MANAGER, active: true)
    ManagerCampusAssignment.create!(user: mgr_a, campus: campus_a, active: true)

    mgr_b = User.create!(phone_number: "13800170003", display_name: "高新店长", wechat_openid: "openid_mb_mx")
    mgr_b.user_roles.create!(role: User::MANAGER, active: true)
    ManagerCampusAssignment.create!(user: mgr_b, campus: campus_b, active: true)

    tutor_a_user = User.create!(phone_number: "13800170011", display_name: "锦江张老师", wechat_openid: "openid_ta_mx")
    tutor_a_user.user_roles.create!(role: User::TUTOR, active: true)
    tutor_assignment_a = TutorAssignment.create!(
      user: tutor_a_user,
      campus: campus_a,
      care_group: group_a,
      tutor_name: "锦江张老师",
      phone_number: tutor_a_user.phone_number,
      active: true
    )

    tutor_b_user = User.create!(phone_number: "13800170012", display_name: "高新刘老师", wechat_openid: "openid_tb_mx")
    tutor_b_user.user_roles.create!(role: User::TUTOR, active: true)
    tutor_assignment_b = TutorAssignment.create!(
      user: tutor_b_user,
      campus: campus_b,
      care_group: group_b,
      tutor_name: "高新刘老师",
      phone_number: tutor_b_user.phone_number,
      active: true
    )

    student_a = Student.create!(
      campus: campus_a,
      school_class: class_a,
      care_group: group_a,
      full_name: "陈一鸣",
      nickname: "一鸣",
      grade: 3,
      care_expires_on: today + 30.days,
      lifecycle_status: Student::IN_CARE
    )
    mom_a = User.create!(phone_number: "13800170021", display_name: "一鸣妈妈", wechat_openid: "openid_moma_mx")
    mom_a.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(user: mom_a, student: student_a, relation_label: "妈妈", is_primary: true)

    student_b = Student.create!(
      campus: campus_b,
      school_class: class_b,
      care_group: group_b,
      full_name: "周小满",
      nickname: "小满",
      grade: 3,
      care_expires_on: today + 30.days,
      lifecycle_status: Student::IN_CARE
    )
    mom_b = User.create!(phone_number: "13800170022", display_name: "小满妈妈", wechat_openid: "openid_momb_mx")
    mom_b.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(user: mom_b, student: student_b, relation_label: "妈妈", is_primary: true)

    # 4 GuestLeads covering A-only, B-only, cross-campus referral, and unassigned organic
    guest_u1 = User.create!(phone_number: "13900170001", display_name: "潜客甲", wechat_openid: "openid_g1_mx")
    guest_u2 = User.create!(phone_number: "13900170002", display_name: "潜客乙", wechat_openid: "openid_g2_mx")
    guest_u3 = User.create!(phone_number: "13900170003", display_name: "潜客丙", wechat_openid: "openid_g3_mx")
    guest_u4 = User.create!(phone_number: "13900170004", display_name: "潜客丁", wechat_openid: "openid_g4_mx")

    lead_a_ref = GuestLead.create!(
      user: guest_u1,
      phone_number: guest_u1.phone_number,
      authorized_at: Time.current,
      referrer_parent_user: mom_a,
      referrer_student: student_a,
      referrer_campus: campus_a,
      referrer_relation_label: "妈妈"
    )
    lead_b_ref = GuestLead.create!(
      user: guest_u2,
      phone_number: guest_u2.phone_number,
      authorized_at: Time.current,
      referrer_parent_user: mom_b,
      referrer_student: student_b,
      referrer_campus: campus_b,
      referrer_relation_label: "妈妈"
    )
    lead_cross = GuestLead.create!(
      user: guest_u3,
      phone_number: guest_u3.phone_number,
      authorized_at: Time.current,
      referrer_parent_user: mom_a,
      referrer_student: student_a,
      referrer_campus: campus_a,
      referrer_relation_label: "妈妈"
    )
    lead_organic = GuestLead.create!(
      user: guest_u4,
      phone_number: guest_u4.phone_number,
      authorized_at: Time.current
    )

    pass_a = TrialPass.create!(
      guest_lead: lead_a_ref,
      user: guest_u1,
      campus: campus_a,
      referrer_parent_user: mom_a,
      referrer_student: student_a,
      referrer_campus: campus_a,
      phone_number: guest_u1.phone_number,
      child_nickname: "果果",
      school_name: "锦江实验小学",
      grade: 3,
      planned_visit_date: today + 1.day,
      status: TrialPass::STATUS_ISSUED
    )
    pass_b_cross = TrialPass.create!(
      guest_lead: lead_cross,
      user: guest_u3,
      campus: campus_b,
      referrer_parent_user: mom_a,
      referrer_student: student_a,
      referrer_campus: campus_a,
      phone_number: guest_u3.phone_number,
      child_nickname: "麦麦",
      school_name: "高新实验小学",
      grade: 3,
      planned_visit_date: today + 1.day,
      status: TrialPass::STATUS_ISSUED
    )

    {
      campus_a: campus_a,
      campus_b: campus_b,
      class_a: class_a,
      class_b: class_b,
      group_a: group_a,
      group_b: group_b,
      student_a: student_a,
      tutor_assignment_a: tutor_assignment_a,
      tutor_assignment_b: tutor_assignment_b,
      lead_a_ref: lead_a_ref,
      lead_b_ref: lead_b_ref,
      lead_cross: lead_cross,
      lead_organic: lead_organic,
      pass_a: pass_a,
      pass_b_cross: pass_b_cross,
      brand_owner_token: login_as_phone(brand_owner.phone_number),
      mgr_a_token: login_as_phone(mgr_a.phone_number),
      mgr_b_token: login_as_phone(mgr_b.phone_number)
    }
  end
end
