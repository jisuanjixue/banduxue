# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require Rails.root.join("db/seeds/full_demo")

# 后端单一集成测试（工单 01–04）：验证开发环境安全守卫、demo:seed 37 表全量覆盖与幂等性、
# demo:reset 平滑清理、日常托管、深度辅学、成长留存/获客、Solid Queue 零入队与跨角色首屏接口读通。
class DemoSeedsTest < ActionDispatch::IntegrationTest
  test "safety guards reject non-development environment and non-development database by default" do
    existing = Campus.create!(name: "守卫保护测试校区", status: "open")

    assert_raises(DemoSeeds::UnsafeEnvironmentError) do
      DemoSeeds::Runner.seed!
    end

    assert_raises(DemoSeeds::UnsafeEnvironmentError) do
      DemoSeeds::Runner.reset!
    end

    # test 环境库名为 banduxue_test，不以 _development 结尾，即使放行 env 仍应被库名守卫拦截
    assert_raises(DemoSeeds::UnsafeEnvironmentError) do
      DemoSeeds::Runner.reset!(allow_non_development: true, clear_queue: false)
    end

    assert Campus.exists?(existing.id), "守卫拦截后不得删除已有数据"
    assert_raises(ArgumentError) do
      DemoSeeds::Runner.new.send(
        :ensure_user!,
        phone_number: DemoSeeds::RESERVED_CLEAN_GUEST_PHONE,
        display_name: "误创建访客",
        active_role: User::GUEST,
        roles: []
      )
    end
  end

  test "seed populates all 37 business tables idempotently, leaves queues empty, and preserves manual records" do
    enqueued_before = current_enqueued_jobs_count
    summary = DemoSeeds::Runner.seed!(allow_non_development: true)

    assert_equal 37, DemoSeeds::SEEDED_TABLES.size, "应精确声明 37 张业务表"
    ignored_tables = %w[
      schema_migrations
      ar_internal_metadata
      user_sessions
      active_storage_blobs
      active_storage_attachments
      active_storage_variant_records
    ]
    actual_business_tables = (ActiveRecord::Base.connection.tables - ignored_tables).sort
    assert_equal actual_business_tables, DemoSeeds::SEEDED_TABLES.sort, "SEEDED_TABLES 必须与 schema 全部业务表严格一致"

    DemoSeeds::SEEDED_TABLES.each do |table|
      assert_operator summary[:counts].fetch(table), :>, 0, "预期表 #{table} 非空"
    end
    assert_operator ActiveStorage::Blob.count, :>, 0, "应存在私有附件 Blob"
    assert_operator ActiveStorage::Attachment.count, :>, 0, "应存在私有附件 Attachment"
    assert_equal 0, UserSession.count, "demo:seed 不得预建运行时会话"
    assert_equal enqueued_before, current_enqueued_jobs_count, "demo:seed 不得向后台队列投入任何任务"
    assert_solid_queue_empty!

    assert_equal 2, Campus.count
    assert_equal 4, SchoolClass.count
    assert_equal 4, CareGroup.count
    assert_equal 11, Student.count
    assert_not User.exists?(phone_number: DemoSeeds::RESERVED_CLEAN_GUEST_PHONE),
      "13900009999 必须始终保持干净未创建"
    assert_not GuestLead.exists?(phone_number: DemoSeeds::RESERVED_CLEAN_GUEST_PHONE)
    assert_not GuestDiagnosis.exists?(phone_number: DemoSeeds::RESERVED_CLEAN_GUEST_PHONE)
    assert_not TrialPass.exists?(phone_number: DemoSeeds::RESERVED_CLEAN_GUEST_PHONE)

    # 生命周期、空晚托组、长名称晚托组与跨校区转校覆盖
    assert_operator Student.in_care.count, :>=, 6
    assert_operator Student.expiring_soon.count, :>=, 2
    assert_operator Student.effectively_expired.count, :>=, 2
    assert_equal 1, Student.archived.count
    empty_group = CareGroup.find_by!(name: DemoSeeds::EMPTY_CARE_GROUP_NAME)
    assert_equal 0, Student.where(care_group: empty_group).count
    assert CareGroup.exists?(name: DemoSeeds::LONG_CARE_GROUP_NAME)
    assert_equal 1, StudentCampusTransfer.where(reason: DemoSeeds::TRANSFER_REASON_MUCHEN).count

    # 家长绑定边界：6 位满员户、0 位未绑户、3 条固定邀请码
    stu_haoyu = Student.find_by!(full_name: "林浩宇")
    stu_anran = Student.find_by!(full_name: "许安然")
    assert_equal ParentStudentBinding::MAX_PARENTS_PER_STUDENT, ParentStudentBinding.where(student: stu_haoyu).count
    assert_equal 0, ParentStudentBinding.where(student: stu_anran).count
    [
      DemoSeeds::INVITE_TOKEN_LELE,
      DemoSeeds::INVITE_TOKEN_FULL_FAMILY,
      DemoSeeds::INVITE_TOKEN_UNBOUND
    ].each do |token|
      assert ParentBindingInvitation.find_by!(token: token).usable?, "固定邀请码 #{token} 应处于可用状态"
    end

    # 品牌负责人 0 条管理员校区分配；东门分校管理员仅 1 条
    brand_owner = User.find_by!(phone_number: "13800000001")
    manager_east = User.find_by!(phone_number: "13800000004")
    assert_equal 0, brand_owner.manager_campus_assignments.count
    assert_equal 1, manager_east.manager_campus_assignments.active.count

    # 两次 seed 之间插入一条手工记录：二次执行零增量且保留手工记录
    campus_main = Campus.find_by!(name: DemoSeeds::MAIN_CAMPUS_NAME)
    manual_student = Student.create!(
      campus: campus_main,
      full_name: "手工调试学员",
      nickname: "小手",
      grade: 3,
      school_class: campus_main.school_classes.first,
      care_group: campus_main.care_groups.first,
      care_expires_on: Date.current + 10.days
    )
    counts_before = snapshot_table_counts

    DemoSeeds::Runner.seed!(allow_non_development: true)

    assert_equal counts_before, snapshot_table_counts, "同一天重复执行 demo:seed 应保持零增量"
    assert Student.exists?(manual_student.id), "demo:seed 不得删除开发者手工新增记录"
  end

  test "reset truncates tables, clears local storage except .keep, and reseeds cleanly" do
    DemoSeeds::Runner.seed!(allow_non_development: true)
    campus_main = Campus.find_by!(name: DemoSeeds::MAIN_CAMPUS_NAME)
    manual_campus = Campus.create!(name: "待重置临时校区", status: "open")
    assert campus_main.present?

    Dir.mktmpdir do |tmpdir|
      keep_file = File.join(tmpdir, ".keep")
      nested_dir = File.join(tmpdir, "ab", "cd")
      blob_file = File.join(nested_dir, "demo_blob")
      File.write(keep_file, "")
      FileUtils.mkdir_p(nested_dir)
      File.write(blob_file, "fake-bytes")

      summary = DemoSeeds::Runner.reset!(
        allow_non_development: true,
        allow_non_development_db: true,
        clear_queue: false,
        storage_root: tmpdir
      )

      assert_equal 2, summary[:counts].fetch("campuses")
      assert_not Campus.exists?(name: manual_campus.name), "demo:reset 应清空手工临时数据"
      assert File.exist?(keep_file), "demo:reset 必须保留 .keep 文件"
      assert_not File.exist?(blob_file), "demo:reset 应清理本地附件文件"
      assert_not File.exist?(File.join(tmpdir, "ab")), "demo:reset 应清理本地附件子目录"
    end
  end

  test "brand owner sees both campuses while scoped east manager is isolated to east campus" do
    DemoSeeds::Runner.seed!(allow_non_development: true)
    campus_main = Campus.find_by!(name: DemoSeeds::MAIN_CAMPUS_NAME)
    campus_east = Campus.find_by!(name: DemoSeeds::EAST_CAMPUS_NAME)

    owner_token = login_as_phone("13800000001")
    get "/api/v1/manager/campuses", headers: auth_headers(owner_token), as: :json
    assert_response :ok
    assert_equal 2, json_body.fetch("campuses").size

    get "/api/v1/manager/students", headers: auth_headers(owner_token), as: :json
    assert_response :ok
    assert_equal 11, json_body.fetch("students").size

    east_token = login_as_phone("13800000004")
    get "/api/v1/manager/campuses", headers: auth_headers(east_token), as: :json
    assert_response :ok
    assert_equal [ campus_east.id ], json_body.fetch("campuses").map { |c| c.fetch("id") }

    get "/api/v1/manager/students", headers: auth_headers(east_token), as: :json
    assert_response :ok
    east_students = json_body.fetch("students")
    assert_equal 4, east_students.size
    assert east_students.all? { |s| s.fetch("campus_id") == campus_east.id }

    # 显式请求总校学员与新建校区均应被拦截
    get "/api/v1/manager/students", params: { campus_id: campus_main.id }, headers: auth_headers(east_token), as: :json
    assert_response :forbidden
    assert_equal "campus_access_denied", json_body["code"]

    post "/api/v1/manager/campuses",
      params: { name: "越权测试校区", status: "open" },
      headers: auth_headers(east_token),
      as: :json
    assert_response :forbidden
    assert_equal "forbidden_role", json_body["code"]
  end

  test "daily-care flow covers all implemented statuses, private media URLs, stationary async state, and parent isolation" do
    DemoSeeds::Runner.seed!(allow_non_development: true)

    # 1) 4 种已实现出勤态（pending / arrived / departed + 有效 LeaveRequest 派生的 leave）与跨组代管
    stu_lele = Student.find_by!(full_name: "陈乐乐")
    stu_haoyu = Student.find_by!(full_name: "林浩宇")
    stu_xinghe = Student.find_by!(full_name: "顾星禾")
    stu_jingming = Student.find_by!(full_name: "陆景明")
    stu_zimo = Student.find_by!(full_name: "唐子墨")
    stu_muchen = Student.find_by!(full_name: "苏沐辰")
    today = Date.current

    assert_equal AttendanceRecord::DEPARTED, AttendanceRecord.find_by!(student: stu_lele, attendance_date: today).status
    haoyu_att = AttendanceRecord.find_by!(student: stu_haoyu, attendance_date: today)
    assert_equal AttendanceRecord::ARRIVED, haoyu_att.status
    assert haoyu_att.arrived_is_cross_group, "林浩宇当日应记录跨组协同代管"
    assert_equal AttendanceRecord::PENDING, AttendanceRecord.find_by!(student: stu_xinghe, attendance_date: today).status
    assert_equal Attendance::DailyState::STATUS_LEAVE, Attendance::DailyState.load(student: stu_jingming, date: today, today: today).status
    assert LeaveRequest.exists?(student: stu_jingming, status: LeaveRequest::CANCELLED)

    # 2) 辅导任务覆盖 4 种完成状态、共享/自定义与免做，作业清单含长文案
    task_statuses = StudentHomeworkTask.where(homework_date: today).distinct.pluck(:status)
    assert_empty StudentHomeworkTask::STATUSES - task_statuses
    assert StudentHomeworkTask.exists?(task_kind: StudentHomeworkTask::KIND_CUSTOM)
    assert StudentHomeworkTask.exists?(exempt: true)
    assert HomeworkItem.exists?(title: DemoSeeds::LONG_HOMEWORK_TITLE)

    # 3) 每日学情日报覆盖全部 5 种状态 + 已发未读/已发已读 + 昨日置顶明日叮嘱
    report_statuses = DailyReport.distinct.pluck(:status)
    assert_empty DailyReport::STATUSES - report_statuses
    assert DailyReport.sent.where(report_date: today, first_read_at: nil).exists?, "应存在已发送未读日报"
    assert DailyReport.sent.where(report_date: today).where.not(parent_reaction: nil).exists?
    pinned = DailyReports::ParentEngagement.pinned_note_for_student(student_id: stu_lele.id, target_date: today)
    assert_equal DemoSeeds::LONG_NEXT_DAY_NOTE, pinned[:content]

    # 4) ai_generating 保持静止（若误入队列，test 环境 inline 适配器会立刻将其改为非 generating）
    muchen_report = DailyReport.find_by!(student: stu_muchen, report_date: today)
    assert_equal DailyReport::STATUS_AI_GENERATING, muchen_report.status
    if ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: "queue").present?
      assert_equal 0, SolidQueue::Job.count
    end

    # 5) 私有媒体落盘、魔数合法且可签发 15 分钟私有签名 URL
    assert_equal false, MediaAsset.storage_public?
    png_asset = MediaAsset.find_by!(category: "homework")
    wav_asset = MediaAsset.find_by!(category: "voice_comment")
    assert png_asset.file.attached?
    assert wav_asset.file.attached?
    assert png_asset.file.download.start_with?(DemoSeeds::MediaFactory::PNG_SIGNATURE)
    assert wav_asset.file.download.start_with?("RIFF".b)
    ActiveStorage::Current.set(url_options: { host: "127.0.0.1", port: 3000 }) do
      signed = png_asset.issue_signed_url
      assert_equal 900, signed[:expires_in_seconds]
      assert_includes signed[:signed_url], "127.0.0.1:3000"
    end

    # 6) 家长视角无法读取未发送日报（ai_fallback / ai_generating）
    zimo_report = DailyReport.find_by!(student: stu_zimo, report_date: today)
    zimo_token = login_as_phone("13800000108")
    get "/api/v1/parent/students/#{stu_zimo.id}/daily_reports", headers: auth_headers(zimo_token), as: :json
    assert_response :ok
    assert_nil json_body["report"]
    assert_empty json_body.fetch("recent_reports")

    get "/api/v1/parent/students/#{stu_zimo.id}/daily_reports/#{zimo_report.id}", headers: auth_headers(zimo_token), as: :json
    assert_response :not_found

    muchen_token = login_as_phone("13800000110")
    get "/api/v1/parent/students/#{stu_muchen.id}/daily_reports/#{muchen_report.id}", headers: auth_headers(muchen_token), as: :json
    assert_response :not_found
  end

  test "learning-loop tables cover review stages, real A4 PDF, stationary async rows, L2/L3 memory, and parent guide-card gate" do
    DemoSeeds::Runner.seed!(allow_non_development: true)
    today = Date.current
    stu_lele = Student.find_by!(full_name: "陈乐乐")
    stu_yiyi = Student.find_by!(full_name: "周依依")
    stu_nianchu = Student.find_by!(full_name: "何念初")

    # 1) 错题识题、错题主状态与 3/7/21 天复测档位覆盖（含长知识点标签）
    assert_empty [
      MistakeExtraction::STATUS_SUCCEEDED,
      MistakeExtraction::STATUS_FAILED,
      MistakeExtraction::STATUS_RESOLVED_MANUAL,
      MistakeExtraction::STATUS_QUEUED
    ] - MistakeExtraction.distinct.pluck(:status)
    assert_empty MistakeRecord::STATUSES - MistakeRecord.distinct.pluck(:status)
    assert MistakeRecord.where(student: stu_lele, review_stage: MistakeRecord::REVIEW_STAGE_DAY_3).where("next_review_on < ?", today).exists?
    assert MistakeRecord.where(student: stu_lele, review_stage: MistakeRecord::REVIEW_STAGE_DAY_7, next_review_on: today).exists?
    assert MistakeRecord.where(student: stu_lele, review_stage: MistakeRecord::REVIEW_STAGE_DAY_21).where("next_review_on > ?", today).exists?
    assert MistakeRecord.where("knowledge_tags @> ?", [ DemoSeeds::LONG_KNOWLEDGE_TAG ].to_json).exists?

    # 2) 巩固练习卷覆盖 ready/failed/generating（静止态）、已结算/未结算与真实 %PDF- 文件
    ready_sheets = PracticeSheet.where(status: PracticeSheet::STATUS_READY).to_a
    assert_operator ready_sheets.size, :>=, 2
    assert ready_sheets.any?(&:mastered?)
    assert ready_sheets.any? { |sh| !sh.mastered? }
    ready_sheets.each do |sheet|
      assert sheet.pdf_media_asset&.file&.attached?, "练习卷 #{sheet.title} 必须挂载 PDF"
      bytes = sheet.pdf_media_asset.file.download
      assert bytes.start_with?("%PDF-".b), "练习卷 #{sheet.title} 必须为合法 PDF"
      assert_operator bytes.bytesize, :>, 1000
    end
    assert PracticeSheet.exists?(status: PracticeSheet::STATUS_FAILED)
    assert PracticeSheet.exists?(status: PracticeSheet::STATUS_GENERATING)

    # 3) 防剧透启发式讲题卡：全部默认折叠，家长仅能读取已放行卡，draft/ai_fallback 返回 403
    assert MistakeGuideCard.where(answer_default_folded: false).none?
    assert MistakeGuideCard.exists?(status: MistakeGuideCard::STATUS_PUBLISHED, published_via: MistakeGuideCard::PUBLISHED_VIA_DAILY_REPORT)
    assert MistakeGuideCard.exists?(status: MistakeGuideCard::STATUS_PUBLISHED, published_via: MistakeGuideCard::PUBLISHED_VIA_PRACTICE_SHEET)
    assert MistakeGuideCard.exists?(status: MistakeGuideCard::STATUS_QUEUED)

    published_card = MistakeGuideCard.find_by!(status: MistakeGuideCard::STATUS_PUBLISHED, published_via: MistakeGuideCard::PUBLISHED_VIA_DAILY_REPORT)
    draft_card = MistakeGuideCard.find_by!(student: stu_lele, status: MistakeGuideCard::STATUS_DRAFT)
    fallback_card = MistakeGuideCard.find_by!(student: stu_lele, status: MistakeGuideCard::STATUS_AI_FALLBACK)

    parent_token = login_as_phone("13800000003")
    get "/api/v1/parent/students/#{stu_lele.id}/mistakes/#{published_card.mistake_record_id}/guide_card", headers: auth_headers(parent_token), as: :json
    assert_response :ok

    get "/api/v1/parent/students/#{stu_lele.id}/mistakes/#{draft_card.mistake_record_id}/guide_card", headers: auth_headers(parent_token), as: :json
    assert_response :forbidden
    assert_equal "guide_card_not_published", json_body["code"]

    get "/api/v1/parent/students/#{stu_lele.id}/mistakes/#{fallback_card.mistake_record_id}/guide_card", headers: auth_headers(parent_token), as: :json
    assert_response :forbidden
    assert_equal "guide_card_not_published", json_body["code"]

    # 4) L2 自动投影快照与 L3 双区画像（含 2 次修订、2 条反馈及已到期/已归档冻结）
    assert_operator StudentKnowledgeSnapshot.where(student: stu_lele).count, :>=, 3
    lele_profile = StudentTutoringProfile.find_by!(student: stu_lele)
    assert_equal 2, lele_profile.manual_lock_version
    assert_equal 2, lele_profile.ai_version
    assert_nil lele_profile.frozen_at
    assert_equal 2, lele_profile.revisions.count
    assert_equal 2, lele_profile.feedbacks.count
    assert StudentTutoringProfile.find_by!(student: stu_yiyi).frozen_at.present?
    assert StudentTutoringProfile.find_by!(student: stu_nianchu).frozen_at.present?
  end

  test "growth retention, acquisition, handwriting contrast PNGs, QR codes, and cross-role HTTP endpoints succeed" do
    DemoSeeds::Runner.seed!(allow_non_development: true)
    assert_solid_queue_empty!

    stu_lele = Student.find_by!(full_name: "陈乐乐")
    stu_haoyu = Student.find_by!(full_name: "林浩宇")
    stu_yiyi = Student.find_by!(full_name: "周依依")
    stu_muchen = Student.find_by!(full_name: "苏沐辰")

    # 1) 习惯积分账实相符、三类流水齐备，且线下核销使余额低于门槛后已点亮勋章不回收
    assert_empty HabitPointLedger::ENTRY_TYPES - HabitPointLedger.distinct.pluck(:entry_type)
    [ stu_lele, stu_haoyu, stu_muchen, stu_yiyi ].each do |student|
      running_balance = 0
      running_earned = 0
      student.habit_point_ledgers.order(created_at: :asc, id: :asc).each do |entry|
        running_balance += entry.points_delta
        running_earned += entry.points_delta if entry.points_delta.positive?
        assert_operator entry.balance_after, :>=, 0
        assert_equal running_balance, entry.balance_after, "#{student.full_name} 流水余额不连续"
      end
      assert_equal running_balance, student.habit_points_balance
      assert_equal running_earned, student.habit_points_total_earned
    end
    assert_equal 46, stu_lele.habit_points_balance
    assert_equal 71, stu_lele.habit_points_total_earned
    assert_operator stu_lele.student_badges.where("required_total_points_snapshot > ?", stu_lele.habit_points_balance).count, :>=, 1
    assert_equal 27, stu_muchen.habit_points_balance
    assert_equal 42, stu_muchen.habit_points_total_earned
    assert_operator stu_muchen.student_badges.where("required_total_points_snapshot > ?", stu_muchen.habit_points_balance).count, :>=, 1

    # 2) 400×400 暖宣纸田字格书写样本对比图与私有太阳码 PNG
    assert_empty GrowthReport::PERIOD_TYPES - GrowthReport.distinct.pluck(:period_type)
    assert_empty [
      GrowthReport::STATUS_SENT,
      GrowthReport::STATUS_READY_FOR_REVIEW,
      GrowthReport::STATUS_AI_FALLBACK
    ] - GrowthReport.distinct.pluck(:status)

    sent_weekly = GrowthReport.find_by!(student: stu_lele, period_type: GrowthReport::PERIOD_WEEKLY, status: GrowthReport::STATUS_SENT)
    draft_monthly = GrowthReport.find_by!(student: stu_lele, period_type: GrowthReport::PERIOD_MONTHLY, status: GrowthReport::STATUS_READY_FOR_REVIEW)
    fallback_weekly = GrowthReport.find_by!(student: stu_haoyu, period_type: GrowthReport::PERIOD_WEEKLY, status: GrowthReport::STATUS_AI_FALLBACK)
    early_bytes = sent_weekly.early_handwriting_media_asset.file.download
    latest_bytes = sent_weekly.latest_handwriting_media_asset.file.download
    assert early_bytes.start_with?(DemoSeeds::MediaFactory::PNG_SIGNATURE)
    assert latest_bytes.start_with?(DemoSeeds::MediaFactory::PNG_SIGNATURE)
    assert_equal [ 400, 400 ], early_bytes[16, 8].unpack("N2"), "期初书写样本应为 400×400"
    assert_equal [ 400, 400 ], latest_bytes[16, 8].unpack("N2"), "近期书写样本应为 400×400"
    assert_not_equal early_bytes, latest_bytes, "期初与近期书写样本内容应存在明显差异"

    qr_asset = MediaAsset.joins(file_attachment: :blob).find_by!(
      category: "referral_qrcode",
      active_storage_blobs: { filename: "demo_referral_qr_lele.png" }
    )
    assert qr_asset.file.download.start_with?(DemoSeeds::MediaFactory::PNG_SIGNATURE)

    # 3) 潜客线索、访客诊断与 3 种试托体验卡（固定无歧义核销码）
    assert_equal 5, GuestLead.count
    lead_8801 = GuestLead.find_by!(phone_number: "13900008801")
    assert lead_8801.quota_exhausted?
    assert_equal 2, lead_8801.diagnosis_used_count
    assert_equal 2, lead_8801.guest_diagnoses.where(status: GuestDiagnosis::STATUS_SUCCEEDED).count
    assert_equal 1, lead_8801.guest_diagnoses.where(status: GuestDiagnosis::STATUS_FAILED).count
    assert_empty TrialPass::STATUSES - TrialPass.distinct.pluck(:status)
    converted_pass = TrialPass.find_by!(code: DemoSeeds::TRIAL_PASS_CODE_CONVERTED)
    assert_equal TrialPass::STATUS_CONVERTED, converted_pass.status
    assert_equal HabitPointLedger::TYPE_REFERRAL_REWARD, converted_pass.reward_habit_point_ledger&.entry_type

    # 4) 跨角色真实 HTTP JSON 核心首屏读通与隔离核验
    owner_token = login_as_phone("13800000001")
    [
      "/api/v1/manager/workspace",
      "/api/v1/manager/supervision_dashboard",
      "/api/v1/manager/students",
      "/api/v1/manager/campuses",
      "/api/v1/manager/guest_leads",
      "/api/v1/manager/trial_passes"
    ].each do |path|
      get path, headers: auth_headers(owner_token), as: :json
      assert_response :ok, "品牌负责人访问 #{path} 失败"
    end
    get "/api/v1/manager/guest_leads", headers: auth_headers(owner_token), as: :json
    assert_equal 5, json_body.fetch("guest_leads").size
    get "/api/v1/manager/trial_passes", headers: auth_headers(owner_token), as: :json
    assert_equal 3, json_body.fetch("trial_passes").size

    # 单校区受限管理员：仅见东门分校 2 条线索（8802/8805）与 1 张体验卡（BDXDM33M）
    east_token = login_as_phone("13800000004")
    get "/api/v1/manager/supervision_dashboard", headers: auth_headers(east_token), as: :json
    assert_response :ok
    get "/api/v1/manager/guest_leads", headers: auth_headers(east_token), as: :json
    assert_response :ok
    assert_equal %w[13900008802 13900008805], json_body.fetch("guest_leads").map { |l| l.fetch("phone_number") }.sort
    get "/api/v1/manager/trial_passes", headers: auth_headers(east_token), as: :json
    assert_response :ok
    assert_equal [ DemoSeeds::TRIAL_PASS_CODE_REDEEMED ], json_body.fetch("trial_passes").map { |p| p.fetch("code") }

    # 分校辅导老师：东门首屏读通，跨校区读取总校学员被拦截
    tutor_east_token = login_as_phone("13800000005")
    [
      "/api/v1/tutor/workspace",
      "/api/v1/tutor/organization",
      "/api/v1/tutor/students",
      "/api/v1/tutor/attendances",
      "/api/v1/staff/review_queue"
    ].each do |path|
      get path, headers: auth_headers(tutor_east_token), as: :json
      assert_response :ok, "东门辅导老师访问 #{path} 失败"
    end
    get "/api/v1/staff/students/#{stu_lele.id}/daily_report", headers: auth_headers(tutor_east_token), as: :json
    assert_response :forbidden

    # 家长（含在托陈乐乐 + 已到期周依依）：首屏读通，草稿与降级成长报告严格隔离
    parent_token = login_as_phone("13800000003")
    [
      "/api/v1/parent/workspace",
      "/api/v1/parent/students",
      "/api/v1/parent/students/#{stu_lele.id}/daily_overview",
      "/api/v1/parent/students/#{stu_lele.id}/daily_reports",
      "/api/v1/parent/students/#{stu_lele.id}/mistakes",
      "/api/v1/parent/students/#{stu_lele.id}/habit_points",
      "/api/v1/parent/students/#{stu_lele.id}/growth_reports",
      "/api/v1/parent/students/#{stu_lele.id}/referrals",
      "/api/v1/parent/students/#{stu_lele.id}/progress_poster",
      "/api/v1/parent/students/#{stu_yiyi.id}/daily_overview",
      "/api/v1/parent/students/#{stu_yiyi.id}/habit_points",
      "/api/v1/parent/students/#{stu_yiyi.id}/growth_reports"
    ].each do |path|
      get path, headers: auth_headers(parent_token), as: :json
      assert_response :ok, "家长访问 #{path} 失败"
    end
    get "/api/v1/parent/students/#{stu_lele.id}/growth_reports", headers: auth_headers(parent_token), as: :json
    assert_equal [ sent_weekly.id ], json_body.fetch("growth_reports").map { |r| r.fetch("id") }
    get "/api/v1/parent/students/#{stu_lele.id}/growth_reports/#{draft_monthly.id}", headers: auth_headers(parent_token), as: :json
    assert_response :not_found

    haoyu_token = login_as_phone("13800000101")
    get "/api/v1/parent/students/#{stu_haoyu.id}/growth_reports/#{fallback_weekly.id}", headers: auth_headers(haoyu_token), as: :json
    assert_response :not_found

    # 配额已用尽潜客（13900008801）：落地页读通且内部接口拦截
    guest_token = login_as_phone("13900008801")
    get "/api/v1/guest/landing", headers: auth_headers(guest_token), as: :json
    assert_response :ok
    assert_equal true, json_body.fetch("quota_exhausted")
    assert_equal 2, json_body.fetch("used_count")
    assert_equal 0, json_body.fetch("remaining_quota")
    assert_equal 3, json_body.fetch("diagnoses").size
    assert_equal [ DemoSeeds::TRIAL_PASS_CODE_ISSUED ], json_body.fetch("trial_passes").map { |p| p.fetch("code") }
    get "/api/v1/manager/campuses", headers: auth_headers(guest_token), as: :json
    assert_response :forbidden
    assert_equal "guest_access_denied", json_body["code"]
  end

  private

  def snapshot_table_counts
    conn = ActiveRecord::Base.connection
    (DemoSeeds::SEEDED_TABLES + %w[active_storage_blobs active_storage_attachments]).each_with_object({}) do |table, map|
      map[table] = conn.select_value("SELECT COUNT(*) FROM #{conn.quote_table_name(table)}").to_i
    end
  end

  def current_enqueued_jobs_count
    adapter = ActiveJob::Base.queue_adapter
    adapter.respond_to?(:enqueued_jobs) ? adapter.enqueued_jobs.size : 0
  end

  def assert_solid_queue_empty!
    return unless ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: "queue").present?

    assert_equal 0, SolidQueue::Job.count, "Solid Queue 队列必须保持为空"
  end
end
