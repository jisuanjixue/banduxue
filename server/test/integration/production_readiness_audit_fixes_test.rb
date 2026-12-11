require "test_helper"
require "digest/sha1"

class ProductionReadinessAuditFixesTest < ActionDispatch::IntegrationTest
  test "WechatGateway::LiveAdapter normalizes scalar template values, enforces 20-char thing limit, and rescues malformed JSON" do
    adapter = WechatGateway::LiveAdapter.new(
      mini_app_id: "wx_mini_1",
      mini_app_secret: "secret_mini",
      service_app_id: "wx_svc_1",
      service_app_secret: "secret_svc"
    )

    normalized = adapter.send(
      :normalize_template_data,
      {
        thing1: "这是一段超过二十个汉字长度限制的模板提醒文案内容需要自动安全截断",
        thing2: { value: "另一段同样超过二十个字的提醒内容需要被安全截断处理" },
        character_string3: "TP8K3M9Q",
        time4: "2026-12-11 18:30"
      }
    )

    assert_equal 20, normalized.fetch("thing1")[:value].length
    assert_equal 20, normalized.fetch("thing2")[:value].length
    assert_equal({ value: "TP8K3M9Q" }, normalized.fetch("character_string3"))
    assert_equal({ value: "2026-12-11 18:30" }, normalized.fetch("time4"))

    err = assert_raises(WechatGateway::Error) do
      adapter.send(:parse_json!, "<html>502 Bad Gateway</html>", context: "test_endpoint")
    end
    assert_includes err.message, "微信接口响应解析失败"
  end

  test "Wechat service_events webhook verifies signature and syncs/clears User#wechat_service_openid via UnionID" do
    user = User.create!(
      phone_number: "13800190001",
      display_name: "乐乐妈妈",
      wechat_openid: "mini_openid_001",
      wechat_unionid: "unionid_shared_001"
    )
    WechatGateway.adapter.register_service_openid(
      service_openid: "svc_openid_001",
      unionid: "unionid_shared_001"
    )

    prev_token = ENV["WECHAT_SERVICE_EVENT_TOKEN"]
    ENV["WECHAT_SERVICE_EVENT_TOKEN"] = "banduxue_event_token_test"
    timestamp = "1733900000"
    nonce = "nonce123"
    valid_sig = Digest::SHA1.hexdigest([ "banduxue_event_token_test", timestamp, nonce ].sort.join)

    # 1) Invalid signature rejected
    get "/api/v1/wechat/service_events",
      params: { signature: "bad", timestamp: timestamp, nonce: nonce, echostr: "hello_wx" }
    assert_response :unauthorized

    # 2) Valid GET verification echoes echostr
    get "/api/v1/wechat/service_events",
      params: { signature: valid_sig, timestamp: timestamp, nonce: nonce, echostr: "hello_wx" }
    assert_response :ok
    assert_equal "hello_wx", response.body

    # 3) Subscribe XML event links service_openid via UnionID
    subscribe_xml = <<~XML
      <xml>
        <ToUserName><![CDATA[gh_service_account]]></ToUserName>
        <FromUserName><![CDATA[svc_openid_001]]></FromUserName>
        <CreateTime>1733900001</CreateTime>
        <MsgType><![CDATA[event]]></MsgType>
        <Event><![CDATA[subscribe]]></Event>
      </xml>
    XML
    post "/api/v1/wechat/service_events?signature=#{valid_sig}&timestamp=#{timestamp}&nonce=#{nonce}",
      params: subscribe_xml,
      headers: { "CONTENT_TYPE" => "application/xml" }
    assert_response :ok
    assert_equal "success", response.body
    assert_equal "svc_openid_001", user.reload.wechat_service_openid

    # 4) WechatNotifier prioritizes wechat_service_openid over Mini Program wechat_openid
    WechatGateway.adapter.sent_template_messages.clear
    result = Notifications::WechatNotifier.deliver!(
      to: user,
      template_env_key: "WECHAT_TEMPLATE_ATTENDANCE",
      default_template_id: "tpl_att",
      data: { thing1: "已安全到校" },
      page: "pages/workspace/index",
      context_label: "service_openid_test"
    )
    assert_equal 1, result[:delivered]
    assert_equal "svc_openid_001", WechatGateway.adapter.sent_template_messages.last[:openid]

    # 5) Unsubscribe clears service_openid
    unsubscribe_xml = <<~XML
      <xml>
        <ToUserName><![CDATA[gh_service_account]]></ToUserName>
        <FromUserName><![CDATA[svc_openid_001]]></FromUserName>
        <CreateTime>1733900005</CreateTime>
        <MsgType><![CDATA[event]]></MsgType>
        <Event><![CDATA[unsubscribe]]></Event>
      </xml>
    XML
    post "/api/v1/wechat/service_events?signature=#{valid_sig}&timestamp=#{timestamp}&nonce=#{nonce}",
      params: unsubscribe_xml,
      headers: { "CONTENT_TYPE" => "application/xml" }
    assert_response :ok
    assert_nil user.reload.wechat_service_openid
  ensure
    ENV["WECHAT_SERVICE_EVENT_TOKEN"] = prev_token
  end

  test "skip_guest_lead prevents invite-bind login from creating spurious GuestLead and PdfRenderer handles ttc font spec" do
    post "/api/v1/auth/wechat_phone_login",
      params: {
        login_code: "wx_invite_only_1",
        phone_code: "mock_phone:13800190099",
        skip_guest_lead: true
      },
      as: :json
    assert_response :ok
    assert_nil GuestLead.find_by(phone_number: "13800190099")

    assert_equal(
      { file: "/usr/share/fonts/truetype/wqy/wqy-microhei.ttc", font: 0 },
      PracticeSheets::PdfRenderer.font_spec_for("/usr/share/fonts/truetype/wqy/wqy-microhei.ttc")
    )
    assert_equal(
      "/usr/share/fonts/truetype/noto/NotoSansSC-Regular.ttf",
      PracticeSheets::PdfRenderer.font_spec_for("/usr/share/fonts/truetype/noto/NotoSansSC-Regular.ttf")
    )
  end

  test "TutorRosterQuery surfaces expired uninvited students separately for primary-parent invitation" do
    tutor = User.create!(phone_number: "13800190010", display_name: "林老师")
    tutor.user_roles.create!(role: User::TUTOR, active: true)
    campus = Campus.create!(name: "分诊测试校区")
    school_class = campus.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 1)
    group = campus.care_groups.create!(name: "三年级晚托组")
    TutorAssignment.create!(
      user: tutor,
      campus: campus,
      care_group: group,
      tutor_name: tutor.display_name,
      phone_number: tutor.phone_number,
      active: true
    )

    expired_uninvited = Student.create!(
      campus: campus,
      school_class: school_class,
      care_group: group,
      full_name: "王小宝",
      nickname: "小宝",
      grade: 3,
      care_expires_on: Date.current - 3.days,
      lifecycle_status: Student::EXPIRED
    )

    payload = Attendance::TutorRosterQuery.call(user: tutor, care_group_id: group.id)
    assert_equal [], payload[:items]
    assert_equal [ expired_uninvited.id ], payload[:expired_uninvited_students].map { |s| s[:id] }
  end
end
