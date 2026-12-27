require "test_helper"

class NotificationsWechatNotifierTest < ActiveSupport::TestCase
  test "workspace_path builds canonical Mini Program deep links with tab, student, date, referral_code, and scene" do
    assert_equal "pages/workspace/index", Notifications::WechatNotifier.workspace_path
    assert_equal "/pages/workspace/index?referral_code=rp1s2",
      Notifications::WechatNotifier.workspace_path(referral_code: "rp1s2", leading_slash: true)
    assert_equal "/pages/workspace/index?scene=rp1s2c3",
      Notifications::WechatNotifier.workspace_path(scene: "rp1s2c3", leading_slash: true)

    deep_link = Notifications::WechatNotifier.workspace_path(
      tab: "daily",
      student_id: 9,
      date: Date.new(2026, 12, 11)
    )
    assert_equal "pages/workspace/index?date=2026-12-11&student_id=9&tab=daily", deep_link
  end

  test "deliver! resolves Student parents, active Managers only, explicit Users, skips blank openid, and isolates gateway errors" do
    campus = Campus.create!(name: "通知测试校区", address: "测试路 1 号", contact_phone: "020-12345678")
    school_class = campus.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 1)
    care_group = campus.care_groups.create!(name: "三年级组", grade_band_description: "3-4年级")
    student = Student.create!(
      campus: campus, school_class: school_class, care_group: care_group,
      full_name: "赵小明", nickname: "小明", grade: 3, care_expires_on: Date.current + 30.days
    )

    mom = User.create!(phone_number: "13800191001", display_name: "小明妈妈", wechat_openid: "openid_mom_ok")
    dad = User.create!(phone_number: "13800191002", display_name: "小明爸爸", wechat_openid: "openid_dad_fail")
    grandma_no_openid = User.create!(phone_number: "13800191003", display_name: "小明奶奶", wechat_openid: nil)
    ParentStudentBinding.create!(student: student, user: mom, relation_label: "妈妈", is_primary: true)
    ParentStudentBinding.create!(student: student, user: dad, relation_label: "爸爸", is_primary: false)
    ParentStudentBinding.create!(student: student, user: grandma_no_openid, relation_label: "奶奶", is_primary: false)

    active_mgr = User.create!(phone_number: "13800191010", display_name: "在职店长", wechat_openid: "openid_mgr_active")
    active_mgr.user_roles.create!(role: User::MANAGER, active: true)
    inactive_mgr = User.create!(phone_number: "13800191011", display_name: "停用店长", wechat_openid: "openid_mgr_inactive")
    inactive_mgr.user_roles.create!(role: User::MANAGER, active: false)

    # 1) Campus-scoped active managers fan-out excludes inactive manager roles; global :managers is rejected
    WechatGateway.adapter.sent_template_messages.clear
    mgr_res = Notifications::WechatNotifier.deliver!(
      to: campus,
      template_env_key: "TEST_MGR_TPL",
      default_template_id: "tpl_mgr_default",
      data: { thing1: "新试托预约" },
      page: Notifications::WechatNotifier.workspace_path(tab: "leads"),
      context_label: "test_mgr"
    )
    assert_equal({ attempted: 1, delivered: 1, failed: 0 }, mgr_res)
    assert_equal [ "openid_mgr_active" ], WechatGateway.adapter.sent_template_messages.map { |m| m[:openid] }

    assert_raises(ArgumentError) do
      Notifications::WechatNotifier.deliver!(
        to: :managers,
        template_env_key: "TEST_MGR_TPL",
        default_template_id: "tpl_mgr_default",
        data: { thing1: "全局广播禁止" },
        page: Notifications::WechatNotifier.workspace_path(tab: "leads"),
        context_label: "test_mgr_forbidden"
      )
    end

    # 2) Student bound parents fan-out skips nil openid and isolates per-recipient WechatGateway::Error
    flaky_adapter = Class.new(WechatGateway::FakeAdapter) do
      def send_template_message(openid:, template_id:, data:, page: nil)
        raise WechatGateway::Error, "simulated openid failure" if openid == "openid_dad_fail"

        super
      end
    end.new
    WechatGateway.adapter = flaky_adapter

    parent_res = Notifications::WechatNotifier.deliver!(
      to: student,
      template_env_key: "TEST_PARENT_TPL",
      default_template_id: "tpl_parent_default",
      data: { thing1: "学情日报" },
      page: Notifications::WechatNotifier.workspace_path(tab: "daily", student_id: student.id),
      context_label: "test_parent"
    )
    assert_equal({ attempted: 2, delivered: 1, failed: 1 }, parent_res)
    assert_equal [ "openid_mom_ok" ], flaky_adapter.sent_template_messages.map { |m| m[:openid] }

    # 3) Explicit single User & Array<User> deduplication; unsupported audience raises ArgumentError
    WechatGateway.reset_adapter!
    user_res = Notifications::WechatNotifier.deliver!(
      to: [ mom, mom, nil ],
      template_env_key: "TEST_USER_TPL",
      default_template_id: "tpl_user_default",
      data: { thing1: "转介绍奖励" },
      page: Notifications::WechatNotifier.workspace_path(tab: "family", student_id: student.id),
      context_label: "test_user"
    )
    assert_equal({ attempted: 1, delivered: 1, failed: 0 }, user_res)

    assert_raises(ArgumentError) do
      Notifications::WechatNotifier.deliver!(
        to: :unknown_audience,
        template_env_key: "TEST_BAD",
        default_template_id: "tpl_bad",
        data: {},
        page: "pages/workspace/index",
        context_label: "test_bad"
      )
    end
  end
end
