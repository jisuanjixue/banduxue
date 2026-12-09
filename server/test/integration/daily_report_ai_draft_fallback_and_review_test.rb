require "test_helper"

class DailyReportAiDraftFallbackAndReviewTest < ActionDispatch::IntegrationTest
  VALID_PNG = WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES

  test "tutor captures photos and voice, generates grade-band AI draft invisible to parents until human confirm_send" do
    fixture = setup_daily_report_fixture
    today = Date.current.iso8601

    # 1) Initial staff GET returns attendance + homework summary + matched grade band shell
    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report",
      params: { date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    assert_equal "upper_primary", json_body.dig("daily_report", "grade_band")
    assert_includes json_body.dig("daily_report", "grade_band_label"), "3–6年级"
    assert_equal "collecting", json_body.dig("daily_report", "status")
    assert_equal 30, json_body.dig("homework_summary", "total_duration_minutes")

    # 2) Unsafe homework photo is rejected by WechatGateway BEFORE persisting
    unsafe_photo = Rack::Test::UploadedFile.new(
      StringIO.new("UNSAFE_IMAGE_PAYLOAD"), "image/png", true, original_filename: "unsafe_hw.png"
    )
    assert_no_difference [ "MediaAsset.count", "DailyReportPhoto.count" ] do
      post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos",
        params: { report_date: today, file: unsafe_photo, is_handwriting_sample: true },
        headers: auth_headers(fixture[:tutor_a_token])
    end
    assert_response :unprocessable_entity
    assert_equal "content_safety_rejected", json_body["code"]

    # 3) Upload 3 safe photos (with handwriting_sample & contains_mistake flags); 4th photo blocked
    3.times do |idx|
      post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos",
        params: {
          report_date: today,
          file: build_png("homework_#{idx + 1}.png"),
          is_handwriting_sample: idx == 0,
          contains_mistake: idx == 1
        },
        headers: auth_headers(fixture[:tutor_a_token])
      assert_response :created
    end
    assert_equal 3, json_body.dig("daily_report", "photos").size
    first_photo = json_body.dig("daily_report", "photos", 0)
    assert_equal true, first_photo["is_handwriting_sample"]
    assert_equal false, first_photo["contains_mistake"]

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos",
      params: { report_date: today, file: build_png("homework_4.png") },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :unprocessable_entity
    assert_equal "max_photos_exceeded", json_body["code"]

    # Toggle mistake flag on photo 1
    patch "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos/#{first_photo['id']}",
      params: { contains_mistake: true },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal true, json_body.dig("daily_report", "photos", 0, "contains_mistake")

    # 4) Upload private tutor voice recording
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/voice",
      params: { report_date: today, file: build_audio("comment_grade3.mp3") },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created
    voice_asset_id = json_body.dig("daily_report", "voice_media_asset_id")
    assert voice_asset_id.present?

    # 5) Trigger async AI draft generation (Solid Queue runs inline in test env)
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/generate",
      params: { report_date: today, tutor_notes: "今天数学竖式计算有一道进位粗心，已当场订正过关" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    draft_id = json_body.dig("daily_report", "id")
    assert_equal "ready_for_review", json_body.dig("daily_report", "status")
    assert json_body.dig("daily_report", "voice_transcript").present?
    assert json_body.dig("daily_report", "ai_highlight").present?
    assert_includes json_body.dig("daily_report", "ai_detail"), "错因"
    assert json_body.dig("daily_report", "ai_advice").present?

    # Also verify Grade 1-2 student generates lower_primary habit/handwriting-focused draft
    post "/api/v1/staff/students/#{fixture[:stu_grade1].id}/daily_report/generate",
      params: { report_date: today, tutor_notes: "坐姿端正，口算很专注" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "lower_primary", json_body.dig("daily_report", "grade_band")
    assert_equal "ready_for_review", json_body.dig("daily_report", "status")
    assert_includes json_body.dig("daily_report", "ai_highlight"), "习惯"

    # 6) HARD INVARIANT: unsent drafts NEVER notify parents, NEVER appear on parent endpoints,
    #    and bound parents CANNOT sign unsent draft photos or raw tutor voice assets directly!
    assert_equal 0, WechatGateway.adapter.sent_template_messages.size

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/daily_reports",
      params: { date: today },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_nil json_body["report"]
    assert_equal [], json_body["recent_reports"]

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/daily_reports/#{draft_id}",
      headers: auth_headers(fixture[:mom_token])
    assert_response :not_found

    get "/api/v1/media_assets/#{first_photo['media_asset_id']}/signed_url",
      headers: auth_headers(fixture[:mom_token])
    assert_response :forbidden
    assert_equal "media_access_denied", json_body["code"]

    get "/api/v1/media_assets/#{voice_asset_id}/signed_url",
      headers: auth_headers(fixture[:mom_token])
    assert_response :forbidden
    assert_equal "media_access_denied", json_body["code"]

    # 7) Tutor edits & explicitly confirms sending -> status becomes sent + notifies BOTH bound parents (Mom & Dad)
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/confirm_send",
      params: {
        report_date: today,
        ai_highlight: "乐乐今天晚托专注度很高，30 分钟高质量完成数学作业！",
        ai_detail: "竖式进位易错点已当场剖析错因并独立订正过关。",
        ai_advice: "回家后可表扬乐乐主动验算的好习惯。"
      },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "sent", json_body.dig("daily_report", "status")
    assert json_body.dig("daily_report", "sent_at").present?
    assert json_body.dig("share_card", "path").present?
    assert_equal 2, WechatGateway.adapter.sent_template_messages.size

    # 8) Bound parent now sees full sent report with 15-minute private signed URLs for all 3 photos,
    #    and raw tutor voice/notes remain strictly excluded from parent payload and media signing!
    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/daily_reports",
      params: { date: today },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal draft_id, json_body.dig("report", "id")
    assert_equal "sent", json_body.dig("report", "status")
    assert_nil json_body.dig("report", "voice_signed_url")
    assert_nil json_body.dig("report", "voice_transcript")
    assert_nil json_body.dig("report", "tutor_notes")
    assert_equal 30, json_body.dig("report", "homework_summary_snapshot", "total_duration_minutes")
    assert_equal 3, json_body.dig("report", "photos").size
    first_signed_url = json_body.dig("report", "photos", 0, "signed_url")
    assert_equal false, json_body.dig("report", "photos", 0, "storage_public")
    assert_equal 900, json_body.dig("report", "photos", 0, "expires_in_seconds")
    assert first_signed_url.present?

    get first_signed_url
    assert_response :ok
    assert_equal VALID_PNG, response.body.b

    # Raw voice recording stays forbidden to parents even after report is sent
    get "/api/v1/media_assets/#{voice_asset_id}/signed_url",
      headers: auth_headers(fixture[:mom_token])
    assert_response :forbidden
    assert_equal "media_access_denied", json_body["code"]

    # 9) Tutor roster reflects the sent daily_report_status on the student card
    get "/api/v1/tutor/attendances",
      params: { care_group_id: fixture[:group_a].id, date: today },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :ok
    lele_roster = json_body["items"].find { |item| item["student_id"] == fixture[:stu_grade3].id }
    assert_equal "sent", lele_roster["daily_report_status"]

    # 10) Cross-campus Tutor B & unrelated Parent B are strictly blocked (403)
    get "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report",
      headers: auth_headers(fixture[:tutor_b_token])
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/daily_reports",
      headers: auth_headers(fixture[:other_parent_token])
    assert_response :forbidden
    assert_equal "student_access_denied", json_body["code"]
  end

  test "AI 15s timeout or error transitions to ai_fallback, supports retry and standard template send, and expired student keeps parent read-only history" do
    fixture = setup_daily_report_fixture
    today = Date.current.iso8601

    # 1) Simulate 15s hard timeout on AI composition -> report transitions to ai_fallback
    AiGateway.adapter.simulate_timeout!(:compose_educational_content)
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/generate",
      params: { report_date: today, tutor_notes: "今天数学口算速度很快" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "ai_fallback", json_body.dig("daily_report", "status")
    assert_equal "timeout", json_body.dig("daily_report", "ai_fallback_reason")
    assert_includes json_body.dig("daily_report", "ai_fallback_message"), "超时"

    # Hard invariant: ai_fallback is STILL invisible to parents & sends zero pushes
    assert_equal 0, WechatGateway.adapter.sent_template_messages.size
    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/daily_reports",
      params: { date: today },
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_nil json_body["report"]

    # 2) Tutor retries AI after transient failure clears -> succeeds cleanly into ready_for_review
    AiGateway.adapter.reset_simulations!
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/generate",
      params: { report_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "ready_for_review", json_body.dig("daily_report", "status")

    # 3) On Grade 1 student, simulate voice transcription error -> ai_fallback -> apply 1-2 standard template -> Manager confirms send
    post "/api/v1/staff/students/#{fixture[:stu_grade1].id}/daily_report/voice",
      params: { report_date: today, file: build_audio("voice_g1.mp3") },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created

    AiGateway.adapter.simulate_error!(:transcribe_voice, message: "语音节点临时超时")
    post "/api/v1/staff/students/#{fixture[:stu_grade1].id}/daily_report/generate",
      params: { report_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "ai_fallback", json_body.dig("daily_report", "status")
    assert_equal "error", json_body.dig("daily_report", "ai_fallback_reason")

    # Apply Grade 1-2 standard template & verify habit/handwriting focus
    post "/api/v1/staff/students/#{fixture[:stu_grade1].id}/daily_report/apply_template",
      params: { report_date: today },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :ok
    assert_equal "ready_for_review", json_body.dig("daily_report", "status")
    assert_equal true, json_body.dig("daily_report", "used_standard_template")
    assert_includes json_body.dig("daily_report", "ai_detail"), "书写"

    # Manager explicitly confirms & sends Grade 3 student's report with a photo attached
    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/photos",
      params: { report_date: today, file: build_png("history_photo.png"), is_handwriting_sample: true },
      headers: auth_headers(fixture[:tutor_a_token])
    assert_response :created

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/confirm_send",
      params: { report_date: today },
      headers: auth_headers(fixture[:manager_token]),
      as: :json
    assert_response :ok
    assert_equal "sent", json_body.dig("daily_report", "status")
    sent_report_id = json_body.dig("daily_report", "id")

    # 4) Student transitions to expired: staff writes blocked, parent retains full historical read-only access + warm renewal notice
    fixture[:stu_grade3].update!(care_expires_on: Date.current - 2.days)
    assert_equal Student::EXPIRED, fixture[:stu_grade3].reload.effective_lifecycle_status

    post "/api/v1/staff/students/#{fixture[:stu_grade3].id}/daily_report/generate",
      params: { report_date: (Date.current + 1.day).iso8601, tutor_notes: "尝试为过期学员新建日报" },
      headers: auth_headers(fixture[:tutor_a_token]),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "student_not_in_care", json_body["code"]

    get "/api/v1/parent/students/#{fixture[:stu_grade3].id}/daily_reports",
      headers: auth_headers(fixture[:mom_token])
    assert_response :ok
    assert_equal sent_report_id, json_body.dig("report", "id")
    assert_equal 1, json_body["recent_reports"].size
    assert json_body.dig("report", "photos", 0, "signed_url").present?
    assert_equal "温情留存只读模式", json_body.dig("readonly_expired_notice", "title")
    assert_includes json_body.dig("readonly_expired_notice", "message"), "南门总校"
    assert_equal "13800008800", json_body.dig("readonly_expired_notice", "contact_phone")
  end

  private

  def build_png(filename = "homework.png")
    Rack::Test::UploadedFile.new(StringIO.new(VALID_PNG), "image/png", true, original_filename: filename)
  end

  def build_audio(filename = "comment.mp3")
    Rack::Test::UploadedFile.new(StringIO.new("FAKE_MP3_STREAM_BYTES"), "audio/mpeg", true, original_filename: filename)
  end

  def setup_daily_report_fixture
    campus_a = Campus.create!(name: "南门总校", address: "文教路 88 号", contact_phone: "13800008800")
    campus_b = Campus.create!(name: "东门分校", address: "东门路 18 号", contact_phone: "13800008809")

    class_g3 = campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    class_g1 = campus_a.school_classes.create!(school_name: "实验小学", grade: 1, class_number: 1)
    group_a = campus_a.care_groups.create!(name: "综合辅导组", grade_band_description: "1-6年级")
    group_b = campus_b.care_groups.create!(name: "分校晚托组", grade_band_description: "1-6年级")

    manager = User.create!(phone_number: "13800008810", display_name: "王店长")
    manager.user_roles.create!(role: User::MANAGER, active: true)

    Organization::TutorWhitelistManager.create!(
      campus: campus_a, tutor_name: "李老师", phone_number: "13800008811", care_group: group_a
    )
    Organization::TutorWhitelistManager.create!(
      campus: campus_b, tutor_name: "陈分校老师", phone_number: "13800008812", care_group: group_b
    )
    tutor_a = User.find_by!(phone_number: "13800008811")

    stu_grade3 = Student.create!(
      campus: campus_a, school_class: class_g3, care_group: group_a,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 20.days
    )
    stu_grade1 = Student.create!(
      campus: campus_a, school_class: class_g1, care_group: group_a,
      full_name: "周小芽", nickname: "小芽", grade: 1, care_expires_on: Date.current + 20.days
    )

    mom = User.create!(phone_number: "13800008821", display_name: "乐乐妈妈")
    mom.user_roles.create!(role: User::PARENT, active: true)
    dad = User.create!(phone_number: "13800008822", display_name: "乐乐爸爸")
    dad.user_roles.create!(role: User::PARENT, active: true)
    other_parent = User.create!(phone_number: "13800008823", display_name: "无关家长")
    other_parent.user_roles.create!(role: User::PARENT, active: true)

    ParentStudentBinding.create!(student: stu_grade3, user: mom, relation_label: "妈妈", is_primary: true)
    ParentStudentBinding.create!(student: stu_grade3, user: dad, relation_label: "爸爸", is_primary: false)

    # Record today's homework duration so daily report reads real homework summary
    StudentHomeworkTask.create!(
      campus: campus_a, student: stu_grade3, homework_date: Date.current,
      task_kind: StudentHomeworkTask::KIND_CUSTOM, subject: "数学", title: "竖式计算巩固",
      estimated_minutes: 25, status: StudentHomeworkTask::STATUS_COMPLETED, duration_minutes: 30,
      created_by_user: tutor_a, updated_by_user: tutor_a
    )

    {
      campus_a: campus_a,
      group_a: group_a,
      stu_grade3: stu_grade3,
      stu_grade1: stu_grade1,
      manager_token: login_as_phone("13800008810"),
      tutor_a_token: login_as_phone("13800008811"),
      tutor_b_token: login_as_phone("13800008812"),
      mom_token: login_as_phone("13800008821"),
      dad_token: login_as_phone("13800008822"),
      other_parent_token: login_as_phone("13800008823")
    }
  end
end
