require "test_helper"

class HealthAndGatewayTest < ActionDispatch::IntegrationTest
  test "health endpoint reports ok database, private storage, and fake wechat adapter" do
    get "/api/v1/health"

    assert_response :ok
    assert_equal "ok", json_body["status"]
    assert_equal "ok", json_body["database"]
    assert_equal false, json_body["storage_public"]
    assert_equal "fake", json_body["wechat_adapter"]
  end

  test "test environment strictly blocks outbound external HTTP requests" do
    assert_raises(TestNetworkBlocker::ExternalNetworkBlockedError) do
      Net::HTTP.get(URI("https://api.weixin.qq.com/cgi-bin/token"))
    end
  end

  test "WechatGateway exposes deterministic fake adapter methods without hitting the network" do
    # Template message delivery is recorded deterministically in FakeAdapter
    delivery = WechatGateway.send_template_message(
      openid: "openid_parent_1",
      template_id: "tpl_attendance_arrived",
      data: { student_name: "乐乐", time: "16:35" },
      page: "pages/workspace/index"
    )
    assert_equal true, delivery[:delivered]
    assert_equal 1, WechatGateway.adapter.sent_template_messages.size

    # Unlimited referral QR code returns valid PNG binary bytes
    qr = WechatGateway.generate_unlimited_qrcode(scene: "ref=parent_1", page: "pages/login/index")
    assert_equal "image/png", qr[:content_type]
    assert qr[:bytes].start_with?("\x89PNG\r\n\x1A\n".b), "expected valid PNG header bytes"
  end
end
