require "test_helper"

class PrivacyProgressPosterAndReferralQrcodeTest < ActionDispatch::IntegrationTest
  VALID_PNG = WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES

  test "bound parent fetches privacy-scrubbed progress poster payload across daily_report, badge, and growth_report themes with WechatGateway referral QR code" do
    fixture = setup_poster_fixture
    expected_scene = "rp#{fixture[:mom].id}s#{fixture[:stu_lele].id}c#{fixture[:campus].id}"
    assert_operator expected_scene.length, :<=, 32

    # 1) Unauthenticated, non-parent, and unbound parent are rejected
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/progress_poster"
    assert_response :unauthorized

    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/progress_poster",
      headers: auth_headers(fixture[:manager_token])
    assert_response :forbidden

    stranger = User.create!(phone_number: "13800139799", display_name: "路人妈妈")
    stranger.user_roles.create!(role: User::PARENT, active: true)
    stranger_token = login_as_phone(stranger.phone_number)
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/progress_poster",
      headers: auth_headers(stranger_token)
    assert_response :forbidden

    # 2) Bound parent fetches growth_report theme poster
    WechatGateway.adapter.generated_qrcodes.clear
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/progress_poster",
      params: { theme: "growth_report", growth_report_id: fixture[:growth_report].id },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok

    assert_equal true, json_body["privacy_protected"]
    assert_equal "growth_report", json_body["theme"]
    assert_equal "乐乐", json_body["student_nickname"]
    assert_equal 3, json_body["grade"]
    assert_equal "3年级", json_body["grade_label"]
    assert_equal "乐乐妈妈", json_body["referrer_display_name"]
    assert_equal 3, json_body["metrics"].size

    # Strict minor privacy check: full legal name, school name, class name, and parent phone MUST NOT appear anywhere in response JSON
    raw_json = response.body
    assert_not_includes raw_json, "陈乐乐"
    assert_not_includes raw_json, "实验小学"
    assert_not_includes raw_json, "三年级2班"
    assert_not_includes raw_json, "13800139720"
    assert_nil json_body["full_name"]
    assert_nil json_body["student_full_name"]
    assert_nil json_body["school_name"]
    assert_nil json_body["school_class_name"]

    # Teacher excerpt scrubbed full name -> nickname
    assert_includes json_body["teacher_excerpt"], "乐乐"
    assert_not_includes json_body["teacher_excerpt"], "陈乐乐"

    # Handwriting comparison exposes ONLY approved handwriting samples (never general photo or unsent draft photo)
    hw = json_body["handwriting_comparison"]
    assert_equal true, hw["available"]
    assert_equal fixture[:early_hw_asset].id, hw.dig("early", "media_asset_id")
    assert_equal fixture[:latest_hw_asset].id, hw.dig("latest", "media_asset_id")
    assert hw.dig("early", "signed_url").present?
    assert hw.dig("latest", "signed_url").present?
    assert_equal false, hw.dig("early", "storage_public")

    # WechatGateway generated unlimited QR code with parent + student + campus scene
    assert_equal 1, WechatGateway.adapter.generated_qrcodes.size
    qr_call = WechatGateway.adapter.generated_qrcodes.first
    assert_equal expected_scene, qr_call[:scene]
    assert_equal "pages/workspace/index", qr_call[:page]

    qr = json_body["qrcode"]
    assert_equal expected_scene, qr["scene"]
    assert_equal "pages/workspace/index", qr["page"]
    assert qr["data_uri"].start_with?("data:image/png;base64,")
    assert_equal false, qr.dig("media_asset", "storage_public")
    assert qr.dig("media_asset", "signed_url").present?
    assert_equal "/pages/workspace/index?scene=#{expected_scene}", json_body.dig("share_card", "share_path")

    # Referral QR media asset is accessible to owning parent, NOT to co-parent
    qr_asset_id = qr.dig("media_asset", "media_asset_id")
    get "/api/v1/media_assets/#{qr_asset_id}/signed_url", headers: auth_headers(fixture[:mom_token])
    assert_response :ok

    get "/api/v1/media_assets/#{qr_asset_id}/signed_url", headers: auth_headers(fixture[:dad_token])
    assert_response :forbidden

    # 3) Bound parent fetches daily_report theme poster (reuses cached QR asset without duplicate WechatGateway calls or DB bloat)
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/progress_poster",
      params: { theme: "daily_report", daily_report_id: fixture[:sent_daily_report].id },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal "daily_report", json_body["theme"]
    assert_equal 3, json_body["metrics"].size
    assert_equal qr_asset_id, json_body.dig("qrcode", "media_asset", "media_asset_id")
    assert_equal 1, WechatGateway.adapter.generated_qrcodes.size
    assert_not_includes response.body, "陈乐乐"
    assert_not_includes response.body, "实验小学"
    assert_not_includes response.body, "三(2)班"

    # 4) Bound parent fetches badge theme poster
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/progress_poster",
      params: { theme: "badge", student_badge_id: fixture[:student_badge].id },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal "badge", json_body["theme"]
    assert_includes json_body["headline"], "专注小能手"
    assert_equal 3, json_body["metrics"].size
    assert_not_includes response.body, "陈乐乐"
    assert_not_includes response.body, "实验小学"
  end

  test "unregistered visitor scanning poster referral QR scene locks referrer across GuestDiagnosis, TrialPass, manager feeds, and parent referral ledger" do
    fixture = setup_poster_fixture
    tomorrow = (Date.current + 1.day).iso8601

    # 1) Bound parent fetches progress poster and gets unlimited QR scene
    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/progress_poster",
      params: { theme: "growth_report" },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    scene = json_body.dig("qrcode", "scene")
    assert_equal "rp#{fixture[:mom].id}s#{fixture[:stu_lele].id}c#{fixture[:campus].id}", scene

    # 2) Forged scene with mismatched campus ID is ignored cleanly
    get "/api/v1/guest/landing", params: { scene: "rp#{fixture[:mom].id}s#{fixture[:stu_lele].id}c999999" }
    assert_response :ok
    assert_nil json_body["referrer"]

    # 3) Unregistered new parent scans poster sun-code -> lands on Guest landing with locked endorsement & default campus
    get "/api/v1/guest/landing", params: { scene: scene }
    assert_response :ok
    assert_equal false, json_body["authenticated"]
    assert_equal "同班家长推荐 · 乐乐妈妈邀您体验", json_body.dig("referrer", "endorsement_label")
    assert_equal fixture[:campus].id, json_body["default_campus_id"]
    assert_not_includes response.body, "陈乐乐"
    assert_not_includes response.body, "实验小学"

    # 4) New parent authorizes phone via WeChat login carrying the scanned scene
    post "/api/v1/auth/wechat_phone_login",
      params: {
        login_code: "wx_poster_scan_1",
        phone_code: "mock_phone:13977778888",
        scene: scene
      },
      as: :json
    assert_response :ok
    assert_equal "guest", json_body.dig("user", "active_role")
    guest_token = json_body["token"]

    # 5) Subsequent AI GuestDiagnosis (without re-passing scene) inherits locked referrer
    png_upload = Rack::Test::UploadedFile.new(
      StringIO.new(VALID_PNG), "image/png", true, original_filename: "poster_scan_math.png"
    )
    post "/api/v1/guest/diagnoses",
      params: { file: png_upload, child_grade: 3 },
      headers: auth_headers(guest_token)
    assert_response :created
    assert_equal "乐乐妈妈", json_body.dig("lead", "referrer", "referrer_display_name")

    # 6) Subsequent TrialPass claim (without re-passing scene) inherits locked referrer
    post "/api/v1/guest/trial_passes",
      params: {
        child_nickname: "米米",
        school_name: "育才小学",
        grade: 3,
        campus_id: fixture[:campus].id,
        planned_visit_date: tomorrow
      },
      headers: auth_headers(guest_token),
      as: :json
    assert_response :created
    assert_equal "乐乐妈妈", json_body.dig("trial_pass", "referrer", "referrer_display_name")

    # 7) Manager leads, Manager trial passes, and Mom's referral tracker all reflect the closed viral loop
    get "/api/v1/manager/guest_leads", headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    lead_item = json_body["guest_leads"].find { |l| l["phone_number"] == "13977778888" }
    assert lead_item.present?
    assert_equal fixture[:mom].id, lead_item.dig("referrer", "parent_user_id")

    get "/api/v1/manager/trial_passes", headers: auth_headers(fixture[:manager_token])
    assert_response :ok
    pass_item = json_body["trial_passes"].find { |p| p["phone_number"] == "13977778888" }
    assert pass_item.present?
    assert_equal "米米", pass_item["child_nickname"]
    assert_equal fixture[:mom].id, pass_item.dig("referrer", "parent_user_id")

    get "/api/v1/parent/students/#{fixture[:stu_lele].id}/referrals",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal 1, json_body.dig("summary", "total_count")
    assert_equal "米米", json_body["referrals"].first["child_nickname"]
    assert_equal "139****8888", json_body["referrals"].first["masked_phone"]
  end

  private

  def setup_poster_fixture
    manager = User.create!(phone_number: "13800139710", display_name: "林店长", wechat_openid: "openid_mgr_t17")
    manager.user_roles.create!(role: User::MANAGER, active: true)
    manager_token = login_as_phone(manager.phone_number)

    campus = Campus.create!(
      name: "伴读学东门校区",
      address: "育才路88号",
      contact_phone: "020-88886666",
      status: "open"
    )
    school_class = campus.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    care_group = campus.care_groups.create!(name: "三年级A组", grade_band_description: "3-4年级")

    stu_lele = Student.create!(
      campus: campus,
      school_class: school_class,
      care_group: care_group,
      full_name: "陈乐乐",
      nickname: "乐乐",
      grade: 3,
      care_expires_on: Date.current + 30.days,
      lifecycle_status: Student::IN_CARE,
      habit_points_balance: 45,
      habit_points_total_earned: 65
    )

    mom = User.create!(phone_number: "13800139720", display_name: "乐乐妈妈", wechat_openid: "openid_mom_t17")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(user: mom, student: stu_lele, relation_label: "妈妈", is_primary: true)
    mom_token = login_as_phone(mom.phone_number)

    dad = User.create!(phone_number: "13800139721", display_name: "乐乐爸爸", wechat_openid: "openid_dad_t17")
    dad.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(user: dad, student: stu_lele, relation_label: "爸爸", is_primary: false)
    dad_token = login_as_phone(dad.phone_number)

    badge = HonorBadge.create!(
      campus: campus,
      name: "专注小能手",
      icon_key: "award",
      required_total_points: 50,
      description: "累计获得 50 习惯积分",
      active: true,
      position: 1
    )
    student_badge = stu_lele.student_badges.create!(
      campus: campus,
      honor_badge: badge,
      badge_name_snapshot: badge.name,
      badge_icon_key_snapshot: badge.icon_key,
      required_total_points_snapshot: badge.required_total_points,
      earned_total_points_at_unlock: 65,
      unlocked_on: Date.current,
      unlocked_at: Time.current
    )

    early_hw_asset = Media::PrivateMediaUploader.store_generated!(
      owner_user: manager,
      student: stu_lele,
      campus_id: campus.id,
      category: "handwriting_sample",
      bytes: VALID_PNG,
      filename: "early_hw.png",
      content_type: "image/png"
    )
    latest_hw_asset = Media::PrivateMediaUploader.store_generated!(
      owner_user: manager,
      student: stu_lele,
      campus_id: campus.id,
      category: "handwriting_sample",
      bytes: VALID_PNG,
      filename: "latest_hw.png",
      content_type: "image/png"
    )

    sent_daily_report = DailyReport.create!(
      campus: campus,
      student: stu_lele,
      care_group: care_group,
      operator_user: manager,
      sent_by_user: manager,
      report_date: Date.current,
      grade_band: DailyReport::GRADE_BAND_LOWER,
      status: DailyReport::STATUS_SENT,
      sent_at: Time.current,
      ai_highlight: "陈乐乐今天在实验小学三年级2班的数学作业完成高效，审题仔细，书写工整。"
    )
    sent_daily_report.daily_report_photos.create!(
      media_asset: latest_hw_asset,
      is_handwriting_sample: true,
      position: 1
    )

    growth_report = GrowthReport.create!(
      campus: campus,
      student: stu_lele,
      operator_user: manager,
      sent_by_user: manager,
      period_type: GrowthReport::PERIOD_WEEKLY,
      period_start_on: Date.current - 6.days,
      period_end_on: Date.current,
      title: "乐乐 · 周度成长报告",
      status: GrowthReport::STATUS_SENT,
      sent_at: Time.current,
      ai_summary: "陈乐乐本周在实验小学的作业完成提速明显，书写工整入格。",
      ai_advice: "继续保持每天睡前复盘错题习惯。",
      early_handwriting_media_asset: early_hw_asset,
      early_handwriting_date: Date.current - 20.days,
      latest_handwriting_media_asset: latest_hw_asset,
      latest_handwriting_date: Date.current,
      stats_snapshot: {
        attendance_days: 5,
        avg_daily_duration_minutes: 35,
        duration_delta_minutes: -8,
        mastered_mistakes_count: 14,
        new_mistakes_count: 15,
        earned_habit_points: 25
      }
    )

    {
      manager: manager,
      manager_token: manager_token,
      campus: campus,
      stu_lele: stu_lele,
      mom: mom,
      mom_token: mom_token,
      dad: dad,
      dad_token: dad_token,
      student_badge: student_badge,
      early_hw_asset: early_hw_asset,
      latest_hw_asset: latest_hw_asset,
      sent_daily_report: sent_daily_report,
      growth_report: growth_report
    }
  end
end
