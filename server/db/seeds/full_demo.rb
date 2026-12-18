# frozen_string_literal: true

require "digest"
require "fileutils"
require "pathname"
require_relative "demo_media_factory"

# 仅限本地开发环境的伴读学全量演示假数据编排模块。
# 刻意置于 db/seeds/ 而非 app/，避免被生产环境 Zeitwerk 自动加载。
# 依赖入口：server/lib/tasks/demo.rake 与 server/test/integration/demo_seeds_test.rb。
module DemoSeeds
  class UnsafeEnvironmentError < StandardError; end
  class QueueDatabaseNotReadyError < StandardError; end

  RESERVED_CLEAN_GUEST_PHONE = "13900009999"

  INVITE_TOKEN_LELE = "demo-invite-lele-2026"
  INVITE_TOKEN_FULL_FAMILY = "demo-invite-full-family-2026"
  INVITE_TOKEN_UNBOUND = "demo-invite-unbound-2026"

  # 不含 0/O/1/I 的固定试托体验卡核销码（对应 issued / redeemed / converted）
  TRIAL_PASS_CODE_ISSUED = "BDXDM22K"
  TRIAL_PASS_CODE_REDEEMED = "BDXDM33M"
  TRIAL_PASS_CODE_CONVERTED = "BDXDM44P"

  MAIN_CAMPUS_NAME = "实验小学南门总校"
  EAST_CAMPUS_NAME = "光明小学东门分校"

  LONG_CARE_GROUP_NAME = "光明小学东门分校中高年级错题精讲与自主作业习惯提升晚托组"
  EMPTY_CARE_GROUP_NAME = "东门分校周末预留空晚托组"

  TRANSFER_REASON_MUCHEN = "家庭搬迁至光明小学东门附近，品牌负责人核准跨校区平滑转入并迁移历史学情档案"

  LONG_HOMEWORK_TITLE = "英语第四单元课文朗读三遍并背诵核心句型，同步完成同步练习册第 28–30 页听力拼写与看图写话（请辅导老师重点核对第三人称单数动词变形）"
  LONG_NEXT_DAY_NOTE = "老师您好，乐乐明天下午 17:40 需要提前由爷爷接走去复查视力，麻烦优先安排完成数学两位数乘法竖式订正与语文古诗默写，英语朗读和课外阅读我们晚上回家后再配合打卡完成，非常感谢老师这段时间的耐心辅导！"
  LONG_KNOWLEDGE_TAG = "两位数乘两位数连续进位竖式对位检查专项"

  SKIPPED_METADATA_TABLES = %w[schema_migrations ar_internal_metadata].freeze

  # Ticket 01 覆盖的 13 张组织、账号与学员基础业务表（后续工单 02–04 依次补齐至 37 张）。
  ORG_MATRIX_TABLES = %w[
    campuses
    school_classes
    care_groups
    users
    user_roles
    tutor_assignments
    manager_campus_assignments
    students
    parent_student_bindings
    parent_binding_invitations
    habit_point_rules
    honor_badges
    student_campus_transfers
  ].freeze

  # Ticket 02 覆盖的 8 张日常托管与私有媒体业务表。
  DAILY_CARE_TABLES = %w[
    media_assets
    attendance_records
    leave_requests
    school_homework_lists
    homework_items
    student_homework_tasks
    daily_reports
    daily_report_photos
  ].freeze

  # Ticket 03 覆盖的 10 张深度辅学闭环业务表。
  LEARNING_LOOP_TABLES = %w[
    mistake_extractions
    mistake_records
    mistake_review_batches
    mistake_review_events
    practice_sheets
    mistake_guide_cards
    student_knowledge_snapshots
    student_tutoring_profiles
    student_profile_feedbacks
    student_tutoring_profile_revisions
  ].freeze

  # Ticket 04 覆盖的最后 6 张成长留存与老带新获客业务表（合计 37 张业务表全覆盖）。
  GROWTH_AND_ACQUISITION_TABLES = %w[
    habit_point_ledgers
    student_badges
    growth_reports
    guest_leads
    guest_diagnoses
    trial_passes
  ].freeze

  SEEDED_TABLES = (
    ORG_MATRIX_TABLES +
    DAILY_CARE_TABLES +
    LEARNING_LOOP_TABLES +
    GROWTH_AND_ACQUISITION_TABLES
  ).freeze

  class Runner
    def self.seed!(today: Date.current, allow_non_development: false)
      new(today: today).seed!(allow_non_development: allow_non_development)
    end

    def self.reset!(
      today: Date.current,
      allow_non_development: false,
      allow_non_development_db: false,
      storage_root: nil,
      clear_queue: true
    )
      new(today: today).reset!(
        allow_non_development: allow_non_development,
        allow_non_development_db: allow_non_development_db,
        storage_root: storage_root,
        clear_queue: clear_queue
      )
    end

    def initialize(today: Date.current)
      @today = today.to_date
      @ctx = {
        media: {},
        daily_reports: {},
        daily_report_photos: {},
        mistakes: {},
        review_events: []
      }
      @media_factory = MediaFactory.new
    end

    # 幂等叠加全量演示数据；绝不覆盖或删除开发者手工录入的记录。
    def seed!(allow_non_development: false)
      ensure_development_environment!("seed", allow_non_development: allow_non_development)

      # 复用既有精简 seeds.rb（其内部有 Rails.env.development? 守卫），保持 seeds.rb 零改动。
      load Rails.root.join("db/seeds.rb") if Rails.env.development?

      seed_organization_and_users!
      seed_students_and_bindings!
      seed_invitations_and_transfers!
      seed_attendance_and_leaves!
      seed_homework_lists_and_tasks!
      seed_daily_reports_and_photos!
      seed_mistakes_and_review_loop!
      seed_practice_sheets_and_guide_cards!
      seed_learning_memory_profiles!
      seed_habit_points_and_badges!
      seed_growth_reports!
      seed_acquisition_and_trial_passes!

      build_summary
    end

    # 平滑清空开发库业务表、会话、队列与本地附件（不 DROP DATABASE），再重新播种。
    def reset!(
      allow_non_development: false,
      allow_non_development_db: false,
      storage_root: nil,
      clear_queue: true
    )
      ensure_development_environment!("reset", allow_non_development: allow_non_development)
      queue_config = find_queue_db_config
      ensure_development_databases!(
        allow_non_development_db: allow_non_development_db,
        clear_queue: clear_queue,
        queue_config: queue_config
      )

      truncate_queue_tables!(queue_config) if clear_queue && queue_config.present?
      truncate_primary_tables!
      clear_local_storage!(storage_root: storage_root)

      seed!(allow_non_development: allow_non_development)
    end

    private

    attr_reader :today, :ctx, :media_factory

    # 默认严格拒绝非 development 环境，且严禁读取 ENV 绕过。
    def ensure_development_environment!(action, allow_non_development:)
      return if allow_non_development
      return if Rails.env.development?

      raise UnsafeEnvironmentError,
        "demo:#{action} 仅允许在 development 环境执行（当前环境：#{Rails.env}）"
    end

    # 校验主库以 _development 结尾；队列库兼容 _development 与 _development_queue（如 banduxue_development_queue）。
    def ensure_development_databases!(allow_non_development_db:, clear_queue:, queue_config:)
      return if allow_non_development_db

      primary_db = ActiveRecord::Base.connection_db_config.database.to_s
      unless primary_db.end_with?("_development")
        raise UnsafeEnvironmentError,
          "demo:reset 仅允许操作以 _development 结尾的主数据库（当前：#{primary_db}）"
      end

      return unless clear_queue && queue_config.present?

      queue_db = queue_config.database.to_s
      unless queue_db.end_with?("_development") || queue_db.end_with?("_development_queue")
        raise UnsafeEnvironmentError,
          "demo:reset 仅允许操作开发队列数据库（当前：#{queue_db}）"
      end
    end

    def find_queue_db_config
      ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: "queue")
    end

    def truncate_primary_tables!
      conn = ActiveRecord::Base.connection
      tables = conn.tables - SKIPPED_METADATA_TABLES
      truncate_tables!(conn, tables)
    end

    def truncate_queue_tables!(queue_config)
      conn = SolidQueue::Record.connection
      actual_db = SolidQueue::Record.connection_db_config.database.to_s
      if actual_db != queue_config.database.to_s
        raise QueueDatabaseNotReadyError,
          "SolidQueue::Record 当前连接为 #{actual_db}，与队列库 #{queue_config.database} 不一致，请检查开发环境配置"
      end

      tables = conn.tables - SKIPPED_METADATA_TABLES
      unless tables.include?("solid_queue_jobs")
        raise QueueDatabaseNotReadyError,
          "队列数据库 #{queue_config.database} 尚未载入表结构，请先执行 bin/rails db:prepare"
      end

      truncate_tables!(conn, tables)
    rescue ActiveRecord::NoDatabaseError, ActiveRecord::ConnectionNotEstablished, PG::Error => e
      raise QueueDatabaseNotReadyError,
        "队列数据库 #{queue_config.database} 尚未初始化或无法连接，请先执行 bin/rails db:prepare（#{e.message.lines.first&.strip}）"
    end

    def truncate_tables!(connection, tables)
      return if tables.empty?

      quoted = tables.map { |name| connection.quote_table_name(name) }.join(", ")
      connection.execute("TRUNCATE TABLE #{quoted} RESTART IDENTITY CASCADE")
    end

    def clear_local_storage!(storage_root:)
      root_path = resolve_storage_root(storage_root)
      return if root_path.nil? || !root_path.directory? || root_path.expand_path.to_s == "/"

      root_path.children.each do |entry|
        next if entry.basename.to_s == ".keep"

        FileUtils.rm_rf(entry)
      end
    end

    def resolve_storage_root(storage_root)
      return Pathname.new(storage_root) if storage_root.present?

      service = ActiveStorage::Blob.service
      return nil unless service.is_a?(ActiveStorage::Service::DiskService)

      candidate = Pathname.new(service.root).expand_path
      return nil unless candidate.to_s.start_with?(Rails.root.expand_path.to_s)

      candidate
    end

    def seed_organization_and_users!
      # 1) 核心既有账号（在 test 环境下 seeds.rb 跳过，此处幂等兜底保证两边一致）
      brand_owner = ensure_user!(
        phone_number: "13800000001",
        display_name: "王管理员",
        active_role: User::MANAGER,
        roles: [ User::MANAGER, User::TUTOR, User::PARENT ]
      )
      tutor_li = ensure_user!(
        phone_number: "13800000002",
        display_name: "李辅导老师",
        active_role: User::TUTOR,
        roles: [ User::TUTOR ]
      )
      parent_lele = ensure_user!(
        phone_number: "13800000003",
        display_name: "乐乐妈妈",
        active_role: User::PARENT,
        roles: [ User::PARENT ]
      )

      # 2) 新增演练工作人员账号
      manager_east = ensure_user!(
        phone_number: "13800000004",
        display_name: "张分校管理员",
        active_role: User::MANAGER,
        roles: [ User::MANAGER ]
      )
      tutor_zhao = ensure_user!(
        phone_number: "13800000005",
        display_name: "赵辅导老师",
        active_role: User::TUTOR,
        roles: [ User::TUTOR ]
      )
      tutor_sun = ensure_user!(
        phone_number: "13800000006",
        display_name: "孙辅导老师",
        active_role: User::TUTOR,
        roles: [ User::TUTOR ]
      )

      # 3) 双校区
      campus_main = Campus.find_or_create_by!(name: MAIN_CAMPUS_NAME) do |c|
        c.address = "文教路 88 号二楼"
        c.contact_phone = "13800000001"
        c.status = "open"
      end
      campus_east = Campus.find_or_create_by!(name: EAST_CAMPUS_NAME) do |c|
        c.address = "光明东街 126 号三楼"
        c.contact_phone = "13800000004"
        c.status = "open"
      end

      # 4) 管理员校区分配：品牌负责人 13800000001 严禁创建分配行（0 行 = 全品牌视角）
      ManagerCampusAssignment.find_or_create_by!(user: manager_east, campus: campus_east) do |a|
        a.active = true
      end

      # 5) 4 个日校班级（每校区 2 个）
      class_main_low = campus_main.school_classes.find_or_create_by!(school_name: "实验小学", grade: 1, class_number: 3)
      class_main_mid = campus_main.school_classes.find_or_create_by!(school_name: "实验小学", grade: 3, class_number: 2)
      class_east_low = campus_east.school_classes.find_or_create_by!(school_name: "光明小学", grade: 2, class_number: 4)
      class_east_mid = campus_east.school_classes.find_or_create_by!(school_name: "光明小学", grade: 4, class_number: 1)

      # 6) 4 个晚托组（东门分校含 1 个长名称组 + 1 个 0 学员空状态组）
      group_main_low = campus_main.care_groups.find_or_create_by!(name: "低年级习惯组") do |g|
        g.grade_band_description = "1-2年级（专注坐姿、书写规范与口算习惯）"
      end
      group_main_mid = campus_main.care_groups.find_or_create_by!(name: "中高年级提效组") do |g|
        g.grade_band_description = "3-6年级（分科作业计时与错题当场订正）"
      end
      group_east_long = campus_east.care_groups.find_or_create_by!(name: LONG_CARE_GROUP_NAME) do |g|
        g.grade_band_description = "2-6年级（分科限时完成、错题复测与卷面工整度跟进）"
      end
      group_east_empty = campus_east.care_groups.find_or_create_by!(name: EMPTY_CARE_GROUP_NAME) do |g|
        g.grade_band_description = "预留空组（用于验收接校名册与列表空状态展示）"
      end

      # 7) 辅导老师白名单（必须在指定 care_group.lead_tutor_user 之前创建）
      ensure_tutor_assignment!(campus: campus_main, user: brand_owner, care_group: group_main_low)
      ensure_tutor_assignment!(campus: campus_main, user: tutor_li, care_group: group_main_mid)
      ensure_tutor_assignment!(campus: campus_main, user: tutor_sun, care_group: group_main_low)
      ensure_tutor_assignment!(campus: campus_east, user: tutor_zhao, care_group: group_east_long)

      assign_lead_tutor_if_blank!(group_main_low, brand_owner)
      assign_lead_tutor_if_blank!(group_main_mid, tutor_li)
      assign_lead_tutor_if_blank!(group_east_long, tutor_zhao)

      # 8) 两校区各自独立的习惯积分规则与荣誉勋章门槛
      seed_campus_incentives!(campus_main, main_campus_rules, main_campus_badges)
      seed_campus_incentives!(campus_east, east_campus_rules, east_campus_badges)

      ctx.merge!(
        users: {
          brand_owner: brand_owner,
          tutor_li: tutor_li,
          tutor_sun: tutor_sun,
          tutor_zhao: tutor_zhao,
          manager_east: manager_east,
          parent_lele: parent_lele
        },
        campuses: { main: campus_main, east: campus_east },
        school_classes: {
          main_low: class_main_low,
          main_mid: class_main_mid,
          east_low: class_east_low,
          east_mid: class_east_mid
        },
        care_groups: {
          main_low: group_main_low,
          main_mid: group_main_mid,
          east_long: group_east_long,
          east_empty: group_east_empty
        }
      )
    end

    def seed_students_and_bindings!
      main = ctx.dig(:campuses, :main)
      east = ctx.dig(:campuses, :east)
      cls = ctx[:school_classes]
      grp = ctx[:care_groups]
      owner = ctx.dig(:users, :brand_owner)
      mgr_east = ctx.dig(:users, :manager_east)
      parent_lele = ctx.dig(:users, :parent_lele)
      enrolled_at = today.in_time_zone - 25.days

      # 总校 7 名学员（覆盖在托、即将到期、已到期、已归档、6 人满员户、未绑家长）
      stu_lele = ensure_student!(
        campus: main, full_name: "陈乐乐", nickname: "乐乐", grade: 3,
        school_class: cls[:main_mid], care_group: grp[:main_mid],
        care_expires_on: today + 20.days, created_at: enrolled_at
      )
      stu_haoyu = ensure_student!(
        campus: main, full_name: "林浩宇", nickname: "浩宇", grade: 3,
        school_class: cls[:main_mid], care_group: grp[:main_mid],
        care_expires_on: today + 3.days, created_at: enrolled_at
      )
      stu_yiyi = ensure_student!(
        campus: main, full_name: "周依依", nickname: "依依", grade: 1,
        school_class: cls[:main_low], care_group: grp[:main_low],
        care_expires_on: today - 4.days, created_at: enrolled_at
      )
      stu_zhixing = ensure_student!(
        campus: main, full_name: "沈知行", nickname: "知行", grade: 3,
        school_class: cls[:main_mid], care_group: grp[:main_mid],
        care_expires_on: today + 18.days, created_at: enrolled_at
      )
      stu_anran = ensure_student!(
        campus: main, full_name: "许安然", nickname: "安然", grade: 3,
        school_class: cls[:main_mid], care_group: grp[:main_mid],
        care_expires_on: today + 28.days, created_at: enrolled_at
      )
      stu_zimo = ensure_student!(
        campus: main, full_name: "唐子墨", nickname: "子墨", grade: 1,
        school_class: cls[:main_low], care_group: grp[:main_low],
        care_expires_on: today + 14.days, created_at: enrolled_at
      )
      stu_nianchu = ensure_student!(
        campus: main, full_name: "何念初", nickname: "念初", grade: 1,
        school_class: cls[:main_low], care_group: grp[:main_low],
        care_expires_on: today - 15.days, lifecycle_status: Student::ARCHIVED,
        archived_at: today.in_time_zone - 10.days, created_at: enrolled_at
      )

      # 东门分校 4 名学员（全部放入长名称晚托组；east_empty 严格保持 0 名学员）
      stu_muchen = ensure_student!(
        campus: east, full_name: "苏沐辰", nickname: "沐辰", grade: 4,
        school_class: cls[:east_mid], care_group: grp[:east_long],
        care_expires_on: today + 25.days, created_at: enrolled_at
      )
      stu_xinghe = ensure_student!(
        campus: east, full_name: "顾星禾", nickname: "星禾", grade: 4,
        school_class: cls[:east_mid], care_group: grp[:east_long],
        care_expires_on: today + 2.days, created_at: enrolled_at
      )
      stu_jingming = ensure_student!(
        campus: east, full_name: "陆景明", nickname: "景明", grade: 2,
        school_class: cls[:east_low], care_group: grp[:east_long],
        care_expires_on: today + 30.days, created_at: enrolled_at
      )
      stu_shuyao = ensure_student!(
        campus: east, full_name: "程书瑶", nickname: "书瑶", grade: 2,
        school_class: cls[:east_low], care_group: grp[:east_long],
        care_expires_on: today - 6.days, created_at: enrolled_at
      )

      # 乐乐妈妈（13800000003）绑定乐乐（在托）与依依（已到期）
      ensure_parent_binding!(student: stu_lele, user: parent_lele, relation_label: "妈妈", is_primary: true, invited_by: owner)
      ensure_parent_binding!(student: stu_yiyi, user: parent_lele, relation_label: "妈妈", is_primary: true, invited_by: owner)

      # 林浩宇：达 6 位家长绑定上限（1 首位主家长 + 5 位协管家长）
      haoyu_family = [
        [ "13800000101", "浩宇妈妈", "妈妈", true ],
        [ "13800000102", "浩宇爸爸", "爸爸", false ],
        [ "13800000103", "浩宇爷爷", "爷爷", false ],
        [ "13800000104", "浩宇奶奶", "奶奶", false ],
        [ "13800000105", "浩宇外公", "外公", false ],
        [ "13800000106", "浩宇外婆", "外婆", false ]
      ]
      haoyu_mom = nil
      haoyu_family.each do |phone, name, relation, primary|
        parent = ensure_user!(phone_number: phone, display_name: name, active_role: User::PARENT, roles: [ User::PARENT ])
        haoyu_mom = parent if primary
        ensure_parent_binding!(
          student: stu_haoyu,
          user: parent,
          relation_label: relation,
          is_primary: primary,
          invited_by: primary ? owner : haoyu_mom
        )
      end

      # 其余学员家长绑定（许安然刻意保持 0 位家长绑定）
      parent_zhixing = ensure_user!(phone_number: "13800000107", display_name: "知行妈妈", active_role: User::PARENT, roles: [ User::PARENT ])
      parent_zimo = ensure_user!(phone_number: "13800000108", display_name: "子墨爸爸", active_role: User::PARENT, roles: [ User::PARENT ])
      parent_nianchu = ensure_user!(phone_number: "13800000109", display_name: "念初妈妈", active_role: User::PARENT, roles: [ User::PARENT ])
      parent_muchen = ensure_user!(phone_number: "13800000110", display_name: "沐辰妈妈", active_role: User::PARENT, roles: [ User::PARENT ])
      parent_xinghe = ensure_user!(phone_number: "13800000111", display_name: "星禾爸爸", active_role: User::PARENT, roles: [ User::PARENT ])
      parent_jingming = ensure_user!(phone_number: "13800000112", display_name: "景明妈妈", active_role: User::PARENT, roles: [ User::PARENT ])
      parent_shuyao = ensure_user!(phone_number: "13800000113", display_name: "书瑶妈妈", active_role: User::PARENT, roles: [ User::PARENT ])

      ensure_parent_binding!(student: stu_zhixing, user: parent_zhixing, relation_label: "妈妈", is_primary: true, invited_by: owner)
      ensure_parent_binding!(student: stu_zimo, user: parent_zimo, relation_label: "爸爸", is_primary: true, invited_by: owner)
      # 让三角色品牌负责人 13800000001 切换至家长视角时也可直接查看在托学员档案
      ensure_parent_binding!(student: stu_zimo, user: owner, relation_label: "外公", is_primary: false, invited_by: parent_zimo)
      ensure_parent_binding!(student: stu_nianchu, user: parent_nianchu, relation_label: "妈妈", is_primary: true, invited_by: owner)
      ensure_parent_binding!(student: stu_muchen, user: parent_muchen, relation_label: "妈妈", is_primary: true, invited_by: mgr_east)
      ensure_parent_binding!(student: stu_xinghe, user: parent_xinghe, relation_label: "爸爸", is_primary: true, invited_by: mgr_east)
      ensure_parent_binding!(student: stu_jingming, user: parent_jingming, relation_label: "妈妈", is_primary: true, invited_by: mgr_east)
      ensure_parent_binding!(student: stu_shuyao, user: parent_shuyao, relation_label: "妈妈", is_primary: true, invited_by: mgr_east)

      ctx[:users].merge!(
        haoyu_mom: haoyu_mom,
        zhixing_mom: parent_zhixing,
        zimo_dad: parent_zimo,
        nianchu_mom: parent_nianchu,
        muchen_mom: parent_muchen,
        xinghe_dad: parent_xinghe,
        jingming_mom: parent_jingming,
        shuyao_mom: parent_shuyao
      )
      ctx[:students] = {
        lele: stu_lele,
        haoyu: stu_haoyu,
        yiyi: stu_yiyi,
        zhixing: stu_zhixing,
        anran: stu_anran,
        zimo: stu_zimo,
        nianchu: stu_nianchu,
        muchen: stu_muchen,
        xinghe: stu_xinghe,
        jingming: stu_jingming,
        shuyao: stu_shuyao
      }
    end

    def seed_invitations_and_transfers!
      owner = ctx.dig(:users, :brand_owner)
      parent_lele = ctx.dig(:users, :parent_lele)
      haoyu_mom = ctx.dig(:users, :haoyu_mom)
      students = ctx[:students]
      campuses = ctx[:campuses]
      cls = ctx[:school_classes]
      grp = ctx[:care_groups]
      expires_at = today.in_time_zone + 30.days

      # 3 条固定家长绑定邀请码：正常可复用、6 人满员上限拦截、未绑学员首位主家长绑定
      ensure_invitation!(
        token: INVITE_TOKEN_LELE,
        student: students[:lele],
        issued_by_user: parent_lele,
        invitation_type: ParentBindingInvitation::FAMILY_MEMBER,
        max_uses: 5,
        expires_at: expires_at
      )
      ensure_invitation!(
        token: INVITE_TOKEN_FULL_FAMILY,
        student: students[:haoyu],
        issued_by_user: haoyu_mom,
        invitation_type: ParentBindingInvitation::FAMILY_MEMBER,
        max_uses: 1,
        expires_at: expires_at
      )
      ensure_invitation!(
        token: INVITE_TOKEN_UNBOUND,
        student: students[:anran],
        issued_by_user: owner,
        invitation_type: ParentBindingInvitation::PRIMARY_PARENT,
        max_uses: 1,
        expires_at: expires_at
      )

      # 跨校区转校记录（只追加表，先查后建，绝不 update!）
      existing_transfer = StudentCampusTransfer.find_by(
        student: students[:muchen],
        from_campus: campuses[:main],
        to_campus: campuses[:east],
        reason: TRANSFER_REASON_MUCHEN
      )
      if existing_transfer.nil?
        StudentCampusTransfer.create!(
          student: students[:muchen],
          from_campus: campuses[:main],
          to_campus: campuses[:east],
          from_school_class: cls[:main_mid],
          to_school_class: cls[:east_mid],
          from_care_group: grp[:main_mid],
          to_care_group: grp[:east_long],
          transferred_by_user: owner,
          reason: TRANSFER_REASON_MUCHEN,
          transferred_at: today.in_time_zone - 12.days,
          migrated_counts: {
            active_mistakes_count: 2,
            active_review_queue_count: 1,
            active_practice_sheets_count: 0,
            active_extractions_count: 0,
            active_media_assets_count: 2,
            l2_snapshots_count: 1,
            l3_profiles_count: 1,
            unpublished_guide_cards_count: 0,
            preserved_revisions_count: 1,
            preserved_feedbacks_count: 0,
            preserved_review_events_count: 1
          }
        )
      end
    end

    def ensure_user!(phone_number:, display_name:, active_role:, roles:)
      normalized = User.normalize_phone(phone_number)
      if normalized == RESERVED_CLEAN_GUEST_PHONE
        raise ArgumentError, "预留的干净访客手机号 #{RESERVED_CLEAN_GUEST_PHONE} 严禁被 demo:seed 创建"
      end

      user = User.find_or_create_by!(phone_number: normalized) do |u|
        u.display_name = display_name
        u.active_role = active_role
      end
      roles.each do |role|
        user.user_roles.find_or_create_by!(role: role) { |r| r.active = true }
      end
      user
    end

    def ensure_tutor_assignment!(campus:, user:, care_group:)
      return if TutorAssignment.exists?(campus: campus, phone_number: user.phone_number)

      Organization::TutorWhitelistManager.create!(
        campus: campus,
        tutor_name: user.display_name,
        phone_number: user.phone_number,
        care_group: care_group
      )
    end

    def assign_lead_tutor_if_blank!(care_group, tutor_user)
      return if care_group.lead_tutor_user_id.present?

      care_group.update!(lead_tutor_user: tutor_user)
    end

    def ensure_student!(campus:, full_name:, nickname:, grade:, school_class:, care_group:, care_expires_on:, created_at:, lifecycle_status: nil, archived_at: nil)
      Student.find_or_create_by!(campus: campus, full_name: full_name) do |s|
        s.nickname = nickname
        s.grade = grade
        s.school_class = school_class
        s.care_group = care_group
        s.care_expires_on = care_expires_on
        s.lifecycle_status = lifecycle_status if lifecycle_status.present?
        s.archived_at = archived_at if archived_at.present?
        s.created_at = created_at
      end
    end

    def ensure_parent_binding!(student:, user:, relation_label:, is_primary:, invited_by:)
      existing = ParentStudentBinding.find_by(student: student, user: user)
      return existing if existing.present?
      return nil if ParentStudentBinding.where(student: student).count >= ParentStudentBinding::MAX_PARENTS_PER_STUDENT

      effective_primary = is_primary && !ParentStudentBinding.exists?(student: student, is_primary: true)
      ParentStudentBinding.create!(
        student: student,
        user: user,
        relation_label: relation_label,
        is_primary: effective_primary,
        invited_by_user: invited_by
      )
    end

    def ensure_invitation!(token:, student:, issued_by_user:, invitation_type:, max_uses:, expires_at:)
      ParentBindingInvitation.find_or_create_by!(token: token) do |inv|
        inv.student = student
        inv.issued_by_user = issued_by_user
        inv.invitation_type = invitation_type
        inv.max_uses = max_uses
        inv.used_count = 0
        inv.expires_at = expires_at
      end
    end

    def seed_campus_incentives!(campus, rules, badges)
      rules.each_with_index do |attrs, idx|
        campus.habit_point_rules.find_or_create_by!(label: attrs[:label]) do |r|
          r.points = attrs[:points]
          r.position = idx + 1
        end
      end
      badges.each_with_index do |attrs, idx|
        campus.honor_badges.find_or_create_by!(name: attrs[:name]) do |b|
          b.icon_key = attrs[:icon_key]
          b.required_total_points = attrs[:required_total_points]
          b.description = attrs[:description]
          b.position = idx + 1
        end
      end
    end

    def main_campus_rules
      [
        { label: "高效按时完成作业", points: 5 },
        { label: "书写工整卷面整洁", points: 3 },
        { label: "错题当场独立订正", points: 3 },
        { label: "专注坐得住不离座", points: 2 },
        { label: "营养晚餐光盘行动", points: 2 }
      ]
    end

    def main_campus_badges
      [
        { name: "高效专注小达人", icon_key: "sparkles", required_total_points: 50, description: "累计获得 50 习惯积分" },
        { name: "卷面书法进步星", icon_key: "bookOpen", required_total_points: 100, description: "累计获得 100 习惯积分" },
        { name: "错题清零小博士", icon_key: "shield", required_total_points: 150, description: "累计获得 150 习惯积分" },
        { name: "自律晚托小榜样", icon_key: "award", required_total_points: 220, description: "累计获得 220 习惯积分" }
      ]
    end

    def east_campus_rules
      [
        { label: "入座即开始作业", points: 4 },
        { label: "口算草稿分区清晰", points: 3 },
        { label: "主动复查错题步骤", points: 4 },
        { label: "安静阅读课外读物", points: 2 },
        { label: "桌面文具整理归位", points: 2 }
      ]
    end

    def east_campus_badges
      [
        { name: "东门专注启明星", icon_key: "sparkles", required_total_points: 40, description: "累计获得 40 习惯积分" },
        { name: "工整书写先锋星", icon_key: "bookOpen", required_total_points: 90, description: "累计获得 90 习惯积分" },
        { name: "复测通关小能手", icon_key: "check", required_total_points: 140, description: "累计获得 140 习惯积分" },
        { name: "东门自律荣誉星", icon_key: "heart", required_total_points: 200, description: "累计获得 200 习惯积分" }
      ]
    end

    def seed_attendance_and_leaves!
      u = ctx[:users]
      s = ctx[:students]

      # 当日 4 种已实现出勤态（pending / arrived / departed，以及由有效 LeaveRequest 派生的 leave；代码库无 absent 状态）
      ensure_attendance!(student: s[:lele], date: today, status: AttendanceRecord::DEPARTED, arrived_by: u[:tutor_li], departed_by: u[:tutor_li], arrived_hour: 16, departed_hour: 19)
      # 林浩宇：由同校区低年级组的孙辅导老师跨组代管签到
      ensure_attendance!(student: s[:haoyu], date: today, status: AttendanceRecord::ARRIVED, arrived_by: u[:tutor_sun], arrived_is_cross_group: true, arrived_hour: 16)
      ensure_attendance!(student: s[:zhixing], date: today, status: AttendanceRecord::ARRIVED, arrived_by: u[:tutor_li], arrived_hour: 16)
      ensure_attendance!(student: s[:anran], date: today, status: AttendanceRecord::ARRIVED, arrived_by: u[:tutor_li], arrived_hour: 16)
      ensure_attendance!(student: s[:zimo], date: today, status: AttendanceRecord::ARRIVED, arrived_by: u[:tutor_sun], arrived_hour: 16)
      ensure_attendance!(student: s[:muchen], date: today, status: AttendanceRecord::ARRIVED, arrived_by: u[:tutor_zhao], arrived_hour: 16)
      ensure_attendance!(student: s[:xinghe], date: today, status: AttendanceRecord::PENDING, operator: u[:tutor_zhao])

      # 陆景明：今日有效请假（派生 leave 状态）+ 明日一条已取消请假记录
      ensure_leave_request!(student: s[:jingming], date: today, requested_by: u[:jingming_mom], reason: "下午陪同家人参加学校口腔复查，今日请假一次", status: LeaveRequest::ACTIVE)
      ensure_leave_request!(student: s[:jingming], date: today + 1.day, requested_by: u[:jingming_mom], reason: "原计划参加校外钢琴加课（已改期取消）", status: LeaveRequest::CANCELLED)

      # 历史出勤记录（支撑昨日、3 天前、14 天前及已到期学员的日报与成长报告）
      [ 1, 2, 3, 7, 14 ].each do |offset|
        ensure_attendance!(student: s[:lele], date: today - offset.days, status: AttendanceRecord::DEPARTED, arrived_by: u[:tutor_li], departed_by: u[:tutor_li], arrived_hour: 16, departed_hour: 19)
      end
      [ 1, 3 ].each do |offset|
        ensure_attendance!(student: s[:haoyu], date: today - offset.days, status: AttendanceRecord::DEPARTED, arrived_by: u[:tutor_li], departed_by: u[:tutor_li], arrived_hour: 16, departed_hour: 19)
      end
      ensure_attendance!(student: s[:yiyi], date: today - 7.days, status: AttendanceRecord::DEPARTED, arrived_by: u[:tutor_sun], departed_by: u[:tutor_sun], arrived_hour: 16, departed_hour: 18)
      ensure_attendance!(student: s[:shuyao], date: today - 10.days, status: AttendanceRecord::DEPARTED, arrived_by: u[:tutor_zhao], departed_by: u[:tutor_zhao], arrived_hour: 16, departed_hour: 18)
    end

    def seed_homework_lists_and_tasks!
      u = ctx[:users]
      s = ctx[:students]
      cls = ctx[:school_classes]

      notice_asset = media_factory.ensure_png!(
        filename: "demo_notice_main_mid.png",
        category: "homework_notice",
        uploaded_by: u[:tutor_li],
        owner_user: u[:tutor_li],
        campus: ctx.dig(:campuses, :main),
        theme: :notice,
        variant: 1
      )

      # 4 个日校班级当日学校作业清单（实验小学 3年2班兼容 seeds.rb 既有 2 条 + 追加 1 条长文案 AI OCR 条目）
      list_main_mid = ensure_homework_list!(school_class: cls[:main_mid], date: today, actor: u[:tutor_li], source_media_asset: notice_asset)
      item_m1 = ensure_homework_item!(list: list_main_mid, subject: "数学", title: "课本 P42 两位数乘两位数竖式计算第 1-8 题", estimated_minutes: 20, position: 1, source: HomeworkItem::SOURCE_MANUAL, created_by: u[:tutor_li])
      item_m2 = ensure_homework_item!(list: list_main_mid, subject: "语文", title: "第六单元生字词抄写 2 遍并默写古诗《望天门山》", estimated_minutes: 20, position: 2, source: HomeworkItem::SOURCE_MANUAL, created_by: u[:tutor_li])
      item_m3 = ensure_homework_item!(list: list_main_mid, subject: "英语", title: LONG_HOMEWORK_TITLE, estimated_minutes: 25, position: 3, source: HomeworkItem::SOURCE_AI_OCR, created_by: u[:tutor_li])

      list_main_low = ensure_homework_list!(school_class: cls[:main_low], date: today, actor: u[:tutor_sun])
      item_ml1 = ensure_homework_item!(list: list_main_low, subject: "语文", title: "田字格听写第八课生字 12 个并大声朗读课文", estimated_minutes: 15, position: 1, source: HomeworkItem::SOURCE_MANUAL, created_by: u[:tutor_sun])
      item_ml2 = ensure_homework_item!(list: list_main_low, subject: "数学", title: "20 以内进位加法口算题卡 2 页", estimated_minutes: 15, position: 2, source: HomeworkItem::SOURCE_MANUAL, created_by: u[:tutor_sun])

      list_east_mid = ensure_homework_list!(school_class: cls[:east_mid], date: today, actor: u[:tutor_zhao])
      item_em1 = ensure_homework_item!(list: list_east_mid, subject: "数学", title: "三位数除以两位数应用题专项第 1-6 题", estimated_minutes: 25, position: 1, source: HomeworkItem::SOURCE_MANUAL, created_by: u[:tutor_zhao])
      ensure_homework_item!(list: list_east_mid, subject: "语文", title: "完成第五单元阅读理解两篇并摘抄好词好句", estimated_minutes: 20, position: 2, source: HomeworkItem::SOURCE_MANUAL, created_by: u[:tutor_zhao])

      list_east_low = ensure_homework_list!(school_class: cls[:east_low], date: today, actor: u[:tutor_zhao])
      ensure_homework_item!(list: list_east_low, subject: "语文", title: "看图写话练习《课间十分钟》并配拼音", estimated_minutes: 20, position: 1, source: HomeworkItem::SOURCE_MANUAL, created_by: u[:tutor_zhao])
      ensure_homework_item!(list: list_east_low, subject: "习惯与阅读", title: "自主阅读绘本 15 分钟并整理书包", estimated_minutes: 15, position: 2, source: HomeworkItem::SOURCE_MANUAL, created_by: u[:tutor_zhao])

      # 辅导任务：覆盖共享/自定义、4 种完成状态（not_started / in_progress / completed / corrected）与免做（exempt）
      ensure_shared_task!(student: s[:lele], date: today, item: item_m1, status: StudentHomeworkTask::STATUS_CORRECTED, duration_minutes: 22, actor: u[:tutor_li])
      ensure_shared_task!(student: s[:lele], date: today, item: item_m2, status: StudentHomeworkTask::STATUS_COMPLETED, duration_minutes: 18, actor: u[:tutor_li])
      ensure_shared_task!(student: s[:lele], date: today, item: item_m3, status: StudentHomeworkTask::STATUS_NOT_STARTED, duration_minutes: 0, exempt: true, actor: u[:tutor_li])
      ensure_custom_task!(student: s[:lele], date: today, subject: "数学", title: "个体加餐：竖式进位易错题 4 道专项验算", estimated_minutes: 15, status: StudentHomeworkTask::STATUS_IN_PROGRESS, duration_minutes: 10, position: 10, actor: u[:tutor_li])

      ensure_shared_task!(student: s[:haoyu], date: today, item: item_m1, status: StudentHomeworkTask::STATUS_COMPLETED, duration_minutes: 20, actor: u[:tutor_li])
      ensure_shared_task!(student: s[:haoyu], date: today, item: item_m2, status: StudentHomeworkTask::STATUS_NOT_STARTED, duration_minutes: 0, actor: u[:tutor_li])
      ensure_shared_task!(student: s[:zhixing], date: today, item: item_m1, status: StudentHomeworkTask::STATUS_COMPLETED, duration_minutes: 16, actor: u[:tutor_li])
      ensure_shared_task!(student: s[:zimo], date: today, item: item_ml1, status: StudentHomeworkTask::STATUS_COMPLETED, duration_minutes: 14, actor: u[:tutor_sun])
      ensure_shared_task!(student: s[:zimo], date: today, item: item_ml2, status: StudentHomeworkTask::STATUS_IN_PROGRESS, duration_minutes: 8, actor: u[:tutor_sun])
      ensure_shared_task!(student: s[:muchen], date: today, item: item_em1, status: StudentHomeworkTask::STATUS_CORRECTED, duration_minutes: 24, actor: u[:tutor_zhao])
    end

    def seed_daily_reports_and_photos!
      u = ctx[:users]
      s = ctx[:students]
      main_rule_ids = ctx.dig(:campuses, :main).habit_point_rules.ordered.limit(2).pluck(:id)

      voice_lele = media_factory.ensure_wav!(filename: "demo_voice_lele_today.wav", category: "voice_comment", uploaded_by: u[:tutor_li], owner_user: u[:parent_lele], student: s[:lele])
      voice_anran = media_factory.ensure_wav!(filename: "demo_voice_anran_today.wav", category: "voice_comment", uploaded_by: u[:tutor_li], owner_user: u[:tutor_li], student: s[:anran])

      # 1) 已发送已读 + 家长暖心回应（陈乐乐今日）
      dr_lele_today = ensure_daily_report!(
        student: s[:lele], date: today, status: DailyReport::STATUS_SENT, operator: u[:tutor_li], sent_by: u[:tutor_li],
        sent_at: at_hour(today, 18, 40), voice_media_asset: voice_lele,
        voice_transcript: "乐乐今天入座很快，数学竖式计算有一道进位漏加，讲解后当场独立订正通过，古诗默写全对。",
        tutor_notes: "数学进位口算节奏明显更稳，卷面字迹比上周工整许多。",
        ai_highlight: "今日到校后迅速进入学习状态，语文古诗默写一次通过，数学竖式计算在提示后完成独立订正。",
        ai_detail: "数学两位数乘法竖式用时 22 分钟，发现 1 处十位进位漏写并当场订正；语文生字抄写与默写用时 18 分钟，卷面整洁。",
        ai_advice: "晚间可口头抽查 3 道带连续进位的乘法小题，巩固“先标进位再落位”的检查习惯。",
        first_read_at: at_hour(today, 19, 10), first_read_by_user: u[:parent_lele], first_read_by_label: "乐乐妈妈",
        parent_reaction: "已阅，回家配合巩固", parent_reacted_at: at_hour(today, 19, 12),
        parent_reacted_by_user: u[:parent_lele], parent_reacted_by_label: "乐乐妈妈",
        selected_habit_rule_ids: main_rule_ids
      )
      attach_report_photo!(report: dr_lele_today, filename: "demo_hw_lele_today_1.png", uploaded_by: u[:tutor_li], owner_user: u[:parent_lele], position: 1, contains_mistake: true, variant: 1)
      attach_report_photo!(report: dr_lele_today, filename: "demo_hw_lele_today_2.png", uploaded_by: u[:tutor_li], owner_user: u[:parent_lele], position: 2, is_handwriting_sample: true, theme: :handwriting, handwriting_stage: :latest, variant: 2)

      # 昨日已发送日报：挂接未确认的长明日叮嘱，今日会在老师名册与作业卡片顶部置顶展示
      dr_lele_yday = ensure_daily_report!(
        student: s[:lele], date: today - 1.day, status: DailyReport::STATUS_SENT, operator: u[:tutor_li], sent_by: u[:tutor_li],
        sent_at: at_hour(today - 1.day, 18, 35),
        ai_highlight: "昨日各项书面作业均在晚托内保质完成，坐姿专注。",
        ai_detail: "数学口算与语文练习册节奏平稳，无拖延现象。",
        ai_advice: "继续保持写前通读题干的习惯。",
        first_read_at: at_hour(today - 1.day, 19, 5), first_read_by_user: u[:parent_lele], first_read_by_label: "乐乐妈妈",
        parent_reaction: "老师辛苦了", parent_reacted_at: at_hour(today - 1.day, 19, 6),
        parent_reacted_by_user: u[:parent_lele], parent_reacted_by_label: "乐乐妈妈",
        next_day_note: LONG_NEXT_DAY_NOTE, next_day_note_submitted_at: at_hour(today - 1.day, 19, 8),
        next_day_note_by_user: u[:parent_lele], next_day_note_by_label: "乐乐妈妈",
        selected_habit_rule_ids: main_rule_ids.first(1)
      )
      attach_report_photo!(report: dr_lele_yday, filename: "demo_hw_lele_yday_1.png", uploaded_by: u[:tutor_li], owner_user: u[:parent_lele], position: 1, variant: 3)

      # 历史已发送日报（3 天前与 14 天前，供工单 03/04 错题与书写样本对比关联）
      dr_lele_d3 = ensure_daily_report!(
        student: s[:lele], date: today - 3.days, status: DailyReport::STATUS_SENT, operator: u[:tutor_li], sent_by: u[:tutor_li],
        sent_at: at_hour(today - 3.days, 18, 50),
        ai_highlight: "三日前独立完成了单元测试错题整理。",
        ai_detail: "分数与单位换算两类题目完成复盘。",
        ai_advice: "3 天后可做一次同类巩固复测。",
        first_read_at: at_hour(today - 3.days, 19, 30), first_read_by_user: u[:parent_lele], first_read_by_label: "乐乐妈妈"
      )
      attach_report_photo!(report: dr_lele_d3, filename: "demo_hw_lele_d3_1.png", uploaded_by: u[:tutor_li], owner_user: u[:parent_lele], position: 1, contains_mistake: true, variant: 4)

      dr_lele_d14 = ensure_daily_report!(
        student: s[:lele], date: today - 14.days, status: DailyReport::STATUS_SENT, operator: u[:tutor_li], sent_by: u[:tutor_li],
        sent_at: at_hour(today - 14.days, 18, 45),
        ai_highlight: "两周前完成阶段期初书写基准留档。",
        ai_detail: "作业完成速度适中，字距略宽，后续重点练习田字格占位。",
        ai_advice: "每日抄写前先观察例字结构。",
        first_read_at: at_hour(today - 14.days, 19, 20), first_read_by_user: u[:parent_lele], first_read_by_label: "乐乐妈妈"
      )
      attach_report_photo!(report: dr_lele_d14, filename: "demo_hw_lele_d14_1.png", uploaded_by: u[:tutor_li], owner_user: u[:parent_lele], position: 1, is_handwriting_sample: true, theme: :handwriting, handwriting_stage: :early, variant: 0)

      # 2) 已发送已读 + 最长合法 .roster-reaction-tag（林浩宇，PARENT_REACTIONS 严格白名单校验）
      dr_haoyu_today = ensure_daily_report!(
        student: s[:haoyu], date: today, status: DailyReport::STATUS_SENT, operator: u[:tutor_sun], sent_by: u[:tutor_li],
        sent_at: at_hour(today, 18, 30),
        ai_highlight: "由孙辅导老师协同代管接校，数学竖式计算准确完成。",
        ai_detail: "今日数学 20 分钟完成，语文默写待稍后复查。",
        ai_advice: "托管周期还有 3 天到期，方便时可联系校区确认下期安排。",
        first_read_at: at_hour(today, 18, 55), first_read_by_user: u[:haoyu_mom], first_read_by_label: "浩宇妈妈（首位主家长）",
        parent_reaction: "已阅，回家配合巩固", parent_reacted_at: at_hour(today, 18, 58),
        parent_reacted_by_user: u[:haoyu_mom], parent_reacted_by_label: "浩宇妈妈（首位主家长）"
      )
      attach_report_photo!(report: dr_haoyu_today, filename: "demo_hw_haoyu_today_1.png", uploaded_by: u[:tutor_li], owner_user: u[:haoyu_mom], position: 1, contains_mistake: true, variant: 2)

      # 3) 已发送未读（沈知行，命中管理员看板「家长未读回执跟进」）
      dr_zhixing_today = ensure_daily_report!(
        student: s[:zhixing], date: today, status: DailyReport::STATUS_SENT, operator: u[:tutor_li], sent_by: u[:tutor_li],
        sent_at: at_hour(today, 18, 25),
        ai_highlight: "数学计算速度稳步提升，今日 16 分钟一次全对。",
        ai_detail: "已完成当日数学竖式计算，书写清晰。",
        ai_advice: "保持草稿纸分区列式的好习惯。"
      )
      attach_report_photo!(report: dr_zhixing_today, filename: "demo_hw_zhixing_today_1.png", uploaded_by: u[:tutor_li], owner_user: u[:zhixing_mom], position: 1, variant: 5)

      # 4) 待人工确认草稿（许安然，未绑家长，owner_user 回退为上传老师）
      dr_anran_today = ensure_daily_report!(
        student: s[:anran], date: today, status: DailyReport::STATUS_READY_FOR_REVIEW, operator: u[:tutor_li],
        voice_media_asset: voice_anran,
        voice_transcript: "安然今天态度认真，等待管理员协助绑定首位主家长后再确认发送日报。",
        ai_highlight: "课堂纪律与专注度良好，按计划推进今日各科作业。",
        ai_detail: "已完成核心计算部分，待老师审阅后发送。",
        ai_advice: "请先完成首位主家长邀请绑定以便接收每日学情日报。"
      )
      attach_report_photo!(report: dr_anran_today, filename: "demo_hw_anran_today_1.png", uploaded_by: u[:tutor_li], owner_user: u[:tutor_li], position: 1, variant: 3)

      # 5) AI 超时降级（唐子墨，供验收 15 秒降级横幅与重试/套用模板）
      dr_zimo_today = ensure_daily_report!(
        student: s[:zimo], date: today, status: DailyReport::STATUS_AI_FALLBACK, operator: u[:tutor_sun],
        tutor_notes: "子墨今天生字听写认真，口算还差最后半页。",
        ai_fallback_reason: "timeout",
        ai_fallback_message: "AI 接口响应超时（已达 15 秒上限），已自动切换至降级状态，请重试生成或直接套用 1–2 年级标准模板。"
      )
      attach_report_photo!(report: dr_zimo_today, filename: "demo_hw_zimo_today_1.png", uploaded_by: u[:tutor_sun], owner_user: u[:zimo_dad], position: 1, variant: 1)

      # 6) AI 生成中静止态（苏沐辰，严禁向 Solid Queue 入队，确保前端加载态稳定可测）
      dr_muchen_today = ensure_daily_report!(
        student: s[:muchen], date: today, status: DailyReport::STATUS_AI_GENERATING, operator: u[:tutor_zhao],
        tutor_notes: "沐辰转入东门分校后适应良好，今日三位数除法应用题已全部订正。"
      )
      attach_report_photo!(report: dr_muchen_today, filename: "demo_hw_muchen_today_1.png", uploaded_by: u[:tutor_zhao], owner_user: u[:muchen_mom], position: 1, variant: 4)

      # 7) 草稿采集中（顾星禾，可直接点“生成”测真实异步流转）
      dr_xinghe_today = ensure_daily_report!(
        student: s[:xinghe], date: today, status: DailyReport::STATUS_COLLECTING, operator: u[:tutor_zhao],
        tutor_notes: "待星禾到校签到并补充今日作业照片后发起 AI 整理。"
      )
      attach_report_photo!(report: dr_xinghe_today, filename: "demo_hw_xinghe_today_1.png", uploaded_by: u[:tutor_zhao], owner_user: u[:xinghe_dad], position: 1, variant: 5)

      # 8) 已到期学员历史只读日报（周依依、程书瑶）
      dr_yiyi_hist = ensure_daily_report!(
        student: s[:yiyi], date: today - 7.days, status: DailyReport::STATUS_SENT, operator: u[:tutor_sun], sent_by: u[:tutor_sun],
        sent_at: at_hour(today - 7.days, 18, 20),
        ai_highlight: "依依历史在托期间书写端正，拼音拼读熟练。",
        ai_detail: "已完成当日一年级生字与口算练习，表现棒棒的。",
        ai_advice: "继续保持每天 15 分钟亲子共读。",
        first_read_at: at_hour(today - 7.days, 19, 0), first_read_by_user: u[:parent_lele], first_read_by_label: "乐乐妈妈"
      )
      attach_report_photo!(report: dr_yiyi_hist, filename: "demo_hw_yiyi_hist_1.png", uploaded_by: u[:tutor_sun], owner_user: u[:parent_lele], position: 1, variant: 2)

      dr_shuyao_hist = ensure_daily_report!(
        student: s[:shuyao], date: today - 10.days, status: DailyReport::STATUS_SENT, operator: u[:tutor_zhao], sent_by: u[:tutor_zhao],
        sent_at: at_hour(today - 10.days, 18, 20),
        ai_highlight: "书瑶看图写话表达生动，标点使用规范。",
        ai_detail: "完成当日语文与阅读任务。",
        ai_advice: "鼓励继续积累日常观察句子。"
      )
      attach_report_photo!(report: dr_shuyao_hist, filename: "demo_hw_shuyao_hist_1.png", uploaded_by: u[:tutor_zhao], owner_user: u[:shuyao_mom], position: 1, variant: 0)

      ctx[:daily_reports].merge!(
        lele_today: dr_lele_today,
        lele_yday: dr_lele_yday,
        lele_d3: dr_lele_d3,
        lele_d14: dr_lele_d14,
        haoyu_today: dr_haoyu_today,
        zhixing_today: dr_zhixing_today,
        anran_today: dr_anran_today,
        zimo_today: dr_zimo_today,
        muchen_today: dr_muchen_today,
        xinghe_today: dr_xinghe_today,
        yiyi_hist: dr_yiyi_hist,
        shuyao_hist: dr_shuyao_hist
      )
    end

    def ensure_attendance!(student:, date:, status:, arrived_by: nil, departed_by: nil, operator: nil, arrived_is_cross_group: false, arrived_hour: 16, departed_hour: 19)
      AttendanceRecord.find_or_create_by!(student: student, attendance_date: date) do |rec|
        rec.campus = student.campus
        rec.care_group = student.care_group
        rec.status = status
        rec.operator_user = operator || departed_by || arrived_by
        if status == AttendanceRecord::ARRIVED || status == AttendanceRecord::DEPARTED
          rec.arrived_at = at_hour(date, arrived_hour, 15)
          rec.arrived_by_user = arrived_by
          rec.arrived_is_cross_group = arrived_is_cross_group
        end
        if status == AttendanceRecord::DEPARTED
          rec.departed_at = at_hour(date, departed_hour, 10)
          rec.departed_by_user = departed_by
        end
      end
    end

    def ensure_leave_request!(student:, date:, requested_by:, reason:, status:)
      existing = LeaveRequest.find_by(student: student, attendance_date: date, reason: reason)
      return existing if existing.present?
      return nil if status == LeaveRequest::ACTIVE && LeaveRequest.active.exists?(student: student, attendance_date: date)

      LeaveRequest.create!(
        student: student,
        attendance_date: date,
        requested_by_user: requested_by,
        reason: reason,
        status: status,
        cancelled_at: status == LeaveRequest::CANCELLED ? at_hour(date - 1.day, 15, 0) : nil,
        cancelled_by_user: status == LeaveRequest::CANCELLED ? requested_by : nil
      )
    end

    def ensure_homework_list!(school_class:, date:, actor:, source_media_asset: nil)
      list = SchoolHomeworkList.find_or_create_by!(school_class: school_class, homework_date: date) do |l|
        l.campus = school_class.campus
        l.created_by_user = actor
        l.updated_by_user = actor
        l.source_media_asset = source_media_asset
      end
      if source_media_asset.present? && list.source_media_asset_id.nil?
        list.update!(source_media_asset: source_media_asset)
      end
      list
    end

    def ensure_homework_item!(list:, subject:, title:, estimated_minutes:, position:, source:, created_by:)
      list.homework_items.find_or_create_by!(subject: subject, title: title) do |item|
        item.estimated_minutes = estimated_minutes
        item.position = position
        item.source = source
        item.created_by_user = created_by
      end
    end

    def ensure_shared_task!(student:, date:, item:, status:, duration_minutes:, actor:, exempt: false)
      StudentHomeworkTask.find_or_create_by!(student: student, homework_date: date, homework_item: item) do |t|
        t.campus = student.campus
        t.task_kind = StudentHomeworkTask::KIND_SHARED
        t.subject = item.subject
        t.title = item.title
        t.estimated_minutes = item.estimated_minutes
        t.status = status
        t.duration_minutes = duration_minutes
        t.exempt = exempt
        t.position = item.position
        t.created_by_user = actor
        t.updated_by_user = actor
      end
    end

    def ensure_custom_task!(student:, date:, subject:, title:, estimated_minutes:, status:, duration_minutes:, position:, actor:)
      StudentHomeworkTask.find_or_create_by!(
        student: student,
        homework_date: date,
        task_kind: StudentHomeworkTask::KIND_CUSTOM,
        title: title
      ) do |t|
        t.campus = student.campus
        t.subject = subject
        t.estimated_minutes = estimated_minutes
        t.status = status
        t.duration_minutes = duration_minutes
        t.position = position
        t.created_by_user = actor
        t.updated_by_user = actor
      end
    end

    def ensure_daily_report!(student:, date:, status:, operator:, **attrs)
      DailyReport.find_or_create_by!(student: student, report_date: date) do |r|
        r.campus = student.campus
        r.care_group = student.care_group
        r.grade_band = DailyReport.grade_band_for(student.grade)
        r.status = status
        r.operator_user = operator
        r.homework_summary_snapshot = Homework::StudentTaskManager.daily_summary(student: student, homework_date: date)
        r.sent_by_user = attrs[:sent_by]
        r.sent_at = attrs[:sent_at]
        r.voice_media_asset = attrs[:voice_media_asset]
        r.voice_transcript = attrs[:voice_transcript]
        r.tutor_notes = attrs[:tutor_notes]
        r.ai_highlight = attrs[:ai_highlight]
        r.ai_detail = attrs[:ai_detail]
        r.ai_advice = attrs[:ai_advice]
        r.ai_fallback_reason = attrs[:ai_fallback_reason]
        r.ai_fallback_message = attrs[:ai_fallback_message]
        r.first_read_at = attrs[:first_read_at]
        r.first_read_by_user = attrs[:first_read_by_user]
        r.first_read_by_label = attrs[:first_read_by_label]
        r.parent_reaction = attrs[:parent_reaction]
        r.parent_reacted_at = attrs[:parent_reacted_at]
        r.parent_reacted_by_user = attrs[:parent_reacted_by_user]
        r.parent_reacted_by_label = attrs[:parent_reacted_by_label]
        r.next_day_note = attrs[:next_day_note]
        r.next_day_note_submitted_at = attrs[:next_day_note_submitted_at]
        r.next_day_note_by_user = attrs[:next_day_note_by_user]
        r.next_day_note_by_label = attrs[:next_day_note_by_label]
        r.selected_habit_rule_ids = Array(attrs[:selected_habit_rule_ids])
      end
    end

    def attach_report_photo!(report:, filename:, uploaded_by:, owner_user:, position:, theme: :homework, is_handwriting_sample: false, contains_mistake: false, handwriting_stage: nil, variant: 0)
      asset =
        if handwriting_stage.present?
          media_factory.ensure_handwriting_contrast_png!(
            filename: filename,
            uploaded_by: uploaded_by,
            owner_user: owner_user,
            student: report.student,
            stage: handwriting_stage
          )
        else
          media_factory.ensure_png!(
            filename: filename,
            category: is_handwriting_sample ? "handwriting_sample" : "homework",
            uploaded_by: uploaded_by,
            owner_user: owner_user,
            student: report.student,
            theme: theme,
            variant: variant
          )
        end
      photo = DailyReportPhoto.find_or_create_by!(daily_report: report, media_asset: asset) do |p|
        p.position = position
        p.is_handwriting_sample = is_handwriting_sample
        p.contains_mistake = contains_mistake
      end
      ctx[:daily_report_photos][filename] = photo
      photo
    end

    def at_hour(date, hour, minute = 0)
      date.in_time_zone.change(hour: hour, min: minute, sec: 0)
    end

    def seed_mistakes_and_review_loop!
      u = ctx[:users]
      s = ctx[:students]
      dr = ctx[:daily_reports]
      photos = ctx[:daily_report_photos]

      # 错题原图（独立挂载，供识题失败/手动补录/排队静止态使用）
      img_lele_manual = media_factory.ensure_png!(filename: "demo_mistake_lele_manual.png", category: "mistake", uploaded_by: u[:tutor_li], owner_user: u[:parent_lele], student: s[:lele], theme: :mistake, variant: 1)
      img_haoyu_fail = media_factory.ensure_png!(filename: "demo_mistake_haoyu_fail.png", category: "mistake", uploaded_by: u[:tutor_li], owner_user: u[:haoyu_mom], student: s[:haoyu], theme: :mistake, variant: 2)
      img_zhixing_queued = media_factory.ensure_png!(filename: "demo_mistake_zhixing_queued.png", category: "mistake", uploaded_by: u[:tutor_li], owner_user: u[:zhixing_mom], student: s[:zhixing], theme: :mistake, variant: 3)
      img_muchen = media_factory.ensure_png!(filename: "demo_mistake_muchen.png", category: "mistake", uploaded_by: u[:tutor_zhao], owner_user: u[:muchen_mom], student: s[:muchen], theme: :mistake, variant: 4)

      # 1) 错题识题任务：succeeded / resolved_manual / failed / queued（静止态不入队列）
      photo_lele_today = photos["demo_hw_lele_today_1.png"]
      photo_lele_d3 = photos["demo_hw_lele_d3_1.png"]
      photo_haoyu_today = photos["demo_hw_haoyu_today_1.png"]

      ext_lele_ok = ensure_extraction!(
        student: s[:lele], media_asset: photo_lele_today.media_asset,
        daily_report: dr[:lele_today], daily_report_photo: photo_lele_today,
        recorded_date: today, status: MistakeExtraction::STATUS_SUCCEEDED,
        extracted_count: 1, requested_by: u[:tutor_li], completed_at: at_hour(today, 17, 40)
      )
      ext_lele_manual = ensure_extraction!(
        student: s[:lele], media_asset: img_lele_manual,
        recorded_date: today - 1.day, status: MistakeExtraction::STATUS_RESOLVED_MANUAL,
        extracted_count: 1, error_code: "ai_timeout",
        error_message: "AI 识图超时，辅导老师已手动补录 1 道错题记录。",
        requested_by: u[:tutor_li], completed_at: at_hour(today - 1.day, 18, 10)
      )
      ensure_extraction!(
        student: s[:haoyu], media_asset: img_haoyu_fail,
        recorded_date: today, status: MistakeExtraction::STATUS_FAILED,
        extracted_count: 0, error_code: "ai_timeout",
        error_message: "AI 识图响应超时（已达 15 秒上限），请重试识题或手动补录。",
        requested_by: u[:tutor_li], completed_at: at_hour(today, 17, 50)
      )
      ensure_extraction!(
        student: s[:zhixing], media_asset: img_zhixing_queued,
        recorded_date: today, status: MistakeExtraction::STATUS_QUEUED,
        extracted_count: 0, requested_by: u[:tutor_li]
      )
      ext_haoyu_ok = ensure_extraction!(
        student: s[:haoyu], media_asset: photo_haoyu_today.media_asset,
        daily_report: dr[:haoyu_today], daily_report_photo: photo_haoyu_today,
        recorded_date: today, status: MistakeExtraction::STATUS_SUCCEEDED,
        extracted_count: 1, requested_by: u[:tutor_li], completed_at: at_hour(today, 17, 45)
      )

      # 2) 错题记录：覆盖 3 种主状态 + 3/7/21 天逾期/今日到期/未来待复测 + 长知识点标签（<= 24 字）
      # 创建 MistakeRecord 会通过模型回调同步投影 L2 StudentKnowledgeSnapshot（不入 Solid Queue）。
      m_lele_pending = ensure_mistake!(
        student: s[:lele], recorded_date: today, subject: "数学",
        question_summary: "竖式计算：38 × 47（十位进位漏加导致结果少算 100）",
        knowledge_tags: [ LONG_KNOWLEDGE_TAG, "两位数乘法" ],
        cause_diagnosis: "十位 3×7=21 加上个位进位 5 得 26 时漏标进位数字，末位相加偏移。",
        status: MistakeRecord::STATUS_PENDING, review_stage: MistakeRecord::REVIEW_STAGE_UNSCHEDULED,
        source: MistakeRecord::SOURCE_AI_VISION, actor: u[:tutor_li],
        daily_report: dr[:lele_today], daily_report_photo: photo_lele_today,
        mistake_extraction: ext_lele_ok, source_media_asset: photo_lele_today.media_asset
      )
      m_lele_d3_overdue = ensure_mistake!(
        student: s[:lele], recorded_date: today - 5.days, subject: "数学",
        question_summary: "竖式计算：56 × 29（连续进位时百位未累加）",
        knowledge_tags: [ LONG_KNOWLEDGE_TAG ],
        cause_diagnosis: "计算速度偏快，缺少“标进位—复核对齐”两步习惯。",
        status: MistakeRecord::STATUS_CORRECTED, review_stage: MistakeRecord::REVIEW_STAGE_DAY_3,
        next_review_on: today - 2.days, last_reviewed_at: at_hour(today - 5.days, 18, 0),
        source: MistakeRecord::SOURCE_AI_VISION, actor: u[:tutor_li],
        daily_report: dr[:lele_d3], daily_report_photo: photo_lele_d3,
        source_media_asset: photo_lele_d3.media_asset
      )
      m_lele_d7_due = ensure_mistake!(
        student: s[:lele], recorded_date: today - 7.days, subject: "语文",
        question_summary: "看拼音写词语：「翠绿」「演奏」中「奏」下方误写成「夫」",
        knowledge_tags: [ "易混淆形近字辨析", "生字听写" ],
        cause_diagnosis: "字形下半部结构记忆模糊，未先拆偏旁再落笔。",
        status: MistakeRecord::STATUS_CORRECTED, review_stage: MistakeRecord::REVIEW_STAGE_DAY_7,
        next_review_on: today, last_reviewed_at: at_hour(today - 4.days, 18, 0),
        mastery_evidence_count: 1, source: MistakeRecord::SOURCE_MANUAL, actor: u[:tutor_li]
      )
      m_lele_d21_future = ensure_mistake!(
        student: s[:lele], recorded_date: today - 11.days, subject: "英语",
        question_summary: "单项选择：She ___ (go) to school by bike every day. 误填 go",
        knowledge_tags: [ "第三人称单数变形" ],
        cause_diagnosis: "读题未圈出主语 She 与时间词 every day，忽略动词加 es。",
        status: MistakeRecord::STATUS_CORRECTED, review_stage: MistakeRecord::REVIEW_STAGE_DAY_21,
        next_review_on: today + 10.days, last_reviewed_at: at_hour(today - 2.days, 18, 0),
        mastery_evidence_count: 2, source: MistakeRecord::SOURCE_MANUAL, actor: u[:tutor_li]
      )
      m_lele_mastered = ensure_mistake!(
        student: s[:lele], recorded_date: today - 14.days, subject: "数学",
        question_summary: "单位换算：3 米 5 厘米 = ( ) 厘米，曾误填 35 厘米",
        knowledge_tags: [ "长度单位换算" ],
        cause_diagnosis: "1 米 = 100 厘米进率漏补中间零位；经三次间隔复测已稳定掌握。",
        status: MistakeRecord::STATUS_MASTERED, review_stage: MistakeRecord::REVIEW_STAGE_MASTERED,
        next_review_on: nil, last_reviewed_at: at_hour(today - 2.days, 18, 0),
        mastery_evidence_count: 3, source: MistakeRecord::SOURCE_MANUAL, actor: u[:tutor_li],
        daily_report: dr[:lele_d14]
      )
      m_lele_manual = ensure_mistake!(
        student: s[:lele], recorded_date: today - 1.day, subject: "数学",
        question_summary: "应用题：每箱苹果 24 千克，买 16 箱共重多少千克？（漏写单位）",
        knowledge_tags: [ "两位数乘法", "应用题审题" ],
        cause_diagnosis: "算式与得数正确，答句漏写单位“千克”。",
        status: MistakeRecord::STATUS_PENDING, review_stage: MistakeRecord::REVIEW_STAGE_UNSCHEDULED,
        source: MistakeRecord::SOURCE_MANUAL, actor: u[:tutor_li],
        mistake_extraction: ext_lele_manual, source_media_asset: img_lele_manual
      )
      m_haoyu_pending = ensure_mistake!(
        student: s[:haoyu], recorded_date: today, subject: "数学",
        question_summary: "竖式计算：64 × 35（第二行部分积末尾未与十位对齐）",
        knowledge_tags: [ "两位数乘法" ],
        cause_diagnosis: "十位 3×64=192 的 2 误对齐在个位列。",
        status: MistakeRecord::STATUS_PENDING, review_stage: MistakeRecord::REVIEW_STAGE_UNSCHEDULED,
        source: MistakeRecord::SOURCE_AI_VISION, actor: u[:tutor_li],
        daily_report: dr[:haoyu_today], daily_report_photo: photo_haoyu_today,
        mistake_extraction: ext_haoyu_ok, source_media_asset: photo_haoyu_today.media_asset
      )
      m_muchen_d3_due = ensure_mistake!(
        student: s[:muchen], recorded_date: today - 3.days, subject: "数学",
        question_summary: "三位数除以两位数：432 ÷ 24 试商偏大未及时调商",
        knowledge_tags: [ "三位数除以两位数试商调商" ],
        cause_diagnosis: "将 24 看作 20 试商 2 后余数不够减，未调小继续除。",
        status: MistakeRecord::STATUS_CORRECTED, review_stage: MistakeRecord::REVIEW_STAGE_DAY_3,
        next_review_on: today, last_reviewed_at: at_hour(today - 3.days, 18, 0),
        source: MistakeRecord::SOURCE_AI_VISION, actor: u[:tutor_zhao],
        source_media_asset: img_muchen
      )
      m_yiyi_hist = ensure_mistake!(
        student: s[:yiyi], recorded_date: today - 7.days, subject: "数学",
        question_summary: "20 以内进位加法：8 + 7 误算为 14（凑十法拆分少 1）",
        knowledge_tags: [ "20以内进位加法" ],
        cause_diagnosis: "7 拆成 2 和 5 时口算漏加 1。",
        status: MistakeRecord::STATUS_CORRECTED, review_stage: MistakeRecord::REVIEW_STAGE_DAY_3,
        next_review_on: today - 1.day, last_reviewed_at: at_hour(today - 7.days, 18, 0),
        source: MistakeRecord::SOURCE_MANUAL, actor: u[:tutor_sun],
        daily_report: dr[:yiyi_hist]
      )
      m_nianchu_hist = ensure_mistake!(
        student: s[:nianchu], recorded_date: today - 18.days, subject: "语文",
        question_summary: "声母辨析：平舌音 z 与翘舌音 zh 拼读混淆",
        knowledge_tags: [ "平翘舌音拼读" ],
        cause_diagnosis: "朗读停顿不够，已通过历史复测通关。",
        status: MistakeRecord::STATUS_MASTERED, review_stage: MistakeRecord::REVIEW_STAGE_MASTERED,
        mastery_evidence_count: 3, source: MistakeRecord::SOURCE_MANUAL, actor: u[:tutor_sun]
      )

      ctx[:mistakes].merge!(
        lele_pending: m_lele_pending,
        lele_d3_overdue: m_lele_d3_overdue,
        lele_d7_due: m_lele_d7_due,
        lele_d21_future: m_lele_d21_future,
        lele_mastered: m_lele_mastered,
        lele_manual: m_lele_manual,
        haoyu_pending: m_haoyu_pending,
        muchen_d3_due: m_muchen_d3_due,
        yiyi_hist: m_yiyi_hist,
        nianchu_hist: m_nianchu_hist
      )
    end

    def seed_practice_sheets_and_guide_cards!
      u = ctx[:users]
      s = ctx[:students]
      m = ctx[:mistakes]
      dr = ctx[:daily_reports]

      questions_settled = demo_variant_questions_settled
      questions_today = demo_variant_questions_today

      # 1) 巩固练习卷：已就绪（已结算带 PDF）、已就绪（未结算带 PDF）、生成失败、生成中（静止态）
      sheet_settled = ensure_practice_sheet!(
        student: s[:lele], title: "陈乐乐 · 阶段复测巩固练习卷（已结算）",
        practice_date: today - 2.days, status: PracticeSheet::STATUS_READY,
        source_mistake_ids: [ m[:lele_d21_future].id, m[:lele_mastered].id, m[:lele_d3_overdue].id ],
        questions: questions_settled, created_by: u[:tutor_li],
        completed_at: at_hour(today - 2.days, 17, 10),
        published_at: at_hour(today - 2.days, 17, 20), published_by: u[:tutor_li],
        mastered_at: at_hour(today - 2.days, 18, 15), mastered_by: u[:tutor_li],
        pdf_filename: "demo_sheet_lele_settled.pdf", pdf_owner: u[:parent_lele]
      )
      ensure_practice_sheet!(
        student: s[:lele], title: "陈乐乐 · 今日靶向巩固练习卷（待结算）",
        practice_date: today, status: PracticeSheet::STATUS_READY,
        source_mistake_ids: [ m[:lele_d3_overdue].id, m[:lele_d7_due].id ],
        questions: questions_today, created_by: u[:tutor_li],
        completed_at: at_hour(today, 17, 30),
        published_at: at_hour(today, 17, 35), published_by: u[:tutor_li],
        pdf_filename: "demo_sheet_lele_today.pdf", pdf_owner: u[:parent_lele]
      )
      ensure_practice_sheet!(
        student: s[:haoyu], title: "林浩宇 · 乘法竖式巩固练习卷（生成失败）",
        practice_date: today, status: PracticeSheet::STATUS_FAILED,
        source_mistake_ids: [ m[:haoyu_pending].id ],
        questions: [], created_by: u[:tutor_li],
        error_code: "ai_timeout", error_message: "AI 出题超过 15 秒超时，请点击重试生成。"
      )
      ensure_practice_sheet!(
        student: s[:muchen], title: "苏沐辰 · 除法试商巩固练习卷（生成中静止态）",
        practice_date: today, status: PracticeSheet::STATUS_GENERATING,
        source_mistake_ids: [ m[:muchen_d3_due].id ],
        questions: [], created_by: u[:tutor_zhao]
      )

      # 2) L1 复测结算批次与复测事件（只追加表，先查后建；写入事件会同步更新 L2 快照）
      batch = MistakeReviewBatch.find_by(student: s[:lele], idempotency_key: "demo-batch-lele-01")
      if batch.nil?
        batch = MistakeReviewBatch.create!(
          campus: s[:lele].campus, student: s[:lele], practice_sheet: sheet_settled,
          operator_user: u[:tutor_li], idempotency_key: "demo-batch-lele-01",
          total_count: 3, passed_count: 2, failed_count: 1, mastered_count: 1,
          summary_payload: { "note" => "演示反向勾选复测结算：2 题通过（1 题 21 天通关），1 题回流待复测" },
          settled_at: at_hour(today - 2.days, 18, 15)
        )
      end

      ev1 = ensure_review_event!(
        mistake: m[:lele_mastered], batch: batch, sheet: sheet_settled, operator: u[:tutor_li],
        stage_before: MistakeRecord::REVIEW_STAGE_DAY_21, stage_after: MistakeRecord::REVIEW_STAGE_MASTERED,
        status_before: MistakeRecord::STATUS_CORRECTED, status_after: MistakeRecord::STATUS_MASTERED,
        outcome: MistakeReviewEvent::OUTCOME_PASSED, source: MistakeReviewEvent::SOURCE_PRACTICE_SHEET,
        recorded_at: at_hour(today - 2.days, 18, 15)
      )
      ev2 = ensure_review_event!(
        mistake: m[:lele_d21_future], batch: batch, sheet: sheet_settled, operator: u[:tutor_li],
        stage_before: MistakeRecord::REVIEW_STAGE_DAY_7, stage_after: MistakeRecord::REVIEW_STAGE_DAY_21,
        status_before: MistakeRecord::STATUS_CORRECTED, status_after: MistakeRecord::STATUS_CORRECTED,
        outcome: MistakeReviewEvent::OUTCOME_PASSED, source: MistakeReviewEvent::SOURCE_PRACTICE_SHEET,
        recorded_at: at_hour(today - 2.days, 18, 15)
      )
      ev3 = ensure_review_event!(
        mistake: m[:lele_d3_overdue], batch: batch, sheet: sheet_settled, operator: u[:tutor_li],
        stage_before: MistakeRecord::REVIEW_STAGE_DAY_3, stage_after: MistakeRecord::REVIEW_STAGE_DAY_3,
        status_before: MistakeRecord::STATUS_CORRECTED, status_after: MistakeRecord::STATUS_CORRECTED,
        outcome: MistakeReviewEvent::OUTCOME_FAILED, source: MistakeReviewEvent::SOURCE_PRACTICE_SHEET,
        recorded_at: at_hour(today - 2.days, 18, 15)
      )
      ctx[:review_events] = [ ev1, ev2, ev3 ]

      # 3) 防剧透启发式讲题卡：published（随日报/随练习卷）、draft、ai_fallback、queued（静止态）
      ensure_guide_card!(
        mistake: m[:lele_pending], status: MistakeGuideCard::STATUS_PUBLISHED,
        trigger_source: MistakeGuideCard::TRIGGER_TOP_WEAK,
        published_via: MistakeGuideCard::PUBLISHED_VIA_DAILY_REPORT,
        actor: u[:tutor_li], approved_at: dr[:lele_today].sent_at || at_hour(today, 18, 40),
        step1: "先请学员用彩笔圈出竖式中 38 与 47 的十位数字，口头说一说“7×38”和“40×38”分别表示几个 38。",
        step2: "引导学员每算完一位乘法，把进位的小数字写在对应数位左上角，再对照“先加进位、再写本位”的顺序核对。",
        step3: "请学员独立口述并列式计算 28 × 36，重点检查第二行部分积的末尾对齐位置。",
        answer: "38 × 7 = 266，38 × 40 = 1520，266 + 1520 = 1786。（小检验：28 × 36 = 1008）",
        cache_eligible: true, duration_ms: 1820
      )
      ensure_guide_card!(
        mistake: m[:lele_d3_overdue], status: MistakeGuideCard::STATUS_PUBLISHED,
        trigger_source: MistakeGuideCard::TRIGGER_PRACTICE_SHEET,
        published_via: MistakeGuideCard::PUBLISHED_VIA_PRACTICE_SHEET,
        actor: u[:tutor_li], approved_at: at_hour(today, 17, 35),
        step1: "请学员先遮住原错答，指出 56 × 29 中哪一步会产生连续进位。",
        step2: "提示可用估算校验：把 56 看作 60、29 看作 30，结果应略小于 1800，快速排查是否少加百位。",
        step3: "完成同类练习 46 × 39，并自己用估算复核。",
        answer: "56 × 9 = 504，56 × 20 = 1120，504 + 1120 = 1624。（小检验：46 × 39 = 1794）",
        cache_eligible: true, duration_ms: 1640
      )
      ensure_guide_card!(
        mistake: m[:lele_d7_due], status: MistakeGuideCard::STATUS_DRAFT,
        trigger_source: MistakeGuideCard::TRIGGER_MANUAL, actor: u[:tutor_li],
        step1: "对比「奏」与「春」的上半部分，再把下半部分「天」和「夫」并排写出。",
        step2: "提醒「奏」字底部的撇不出头，可用“演奏音乐看天边”帮助记忆。",
        step3: "在田字格中分别听写「演奏」「节奏」「翠绿」三个词语。",
        answer: "「奏」下方为「天」，非「夫」；正确写法：演奏、翠绿。",
        cache_eligible: false, manually_edited: true, duration_ms: 1490
      )
      ensure_guide_card!(
        mistake: m[:lele_d21_future], status: MistakeGuideCard::STATUS_AI_FALLBACK,
        trigger_source: MistakeGuideCard::TRIGGER_MANUAL, actor: u[:tutor_li],
        fallback_reason: MistakeGuideCard::FALLBACK_REASON_AI_TIMEOUT,
        step1: "【标准模板】请学员先圈出句子主语与表示频率的时间状语。",
        step2: "【标准模板】回顾一般现在时中主语为 he/she/it 时动词的变化规则。",
        step3: "【标准模板】仿写一句以 He 开头的日常上学句子。",
        answer: "主语 She 为第三人称单数，go 以 o 结尾需加 es，正确答案为 goes。",
        cache_eligible: false, duration_ms: 15_000
      )
      ensure_guide_card!(
        mistake: m[:haoyu_pending], status: MistakeGuideCard::STATUS_QUEUED,
        trigger_source: MistakeGuideCard::TRIGGER_MANUAL, actor: u[:tutor_li],
        step1: "", step2: "", step3: "", answer: ""
      )
    end

    def seed_learning_memory_profiles!
      u = ctx[:users]
      s = ctx[:students]
      m = ctx[:mistakes]
      events = ctx[:review_events]

      # 陈乐乐：在托活跃 L3 双区画像（2 条人工修订记录 + 2 条纠偏反馈：1 已吸收、1 待吸收）
      lele = s[:lele]
      lele_profile = StudentTutoringProfile.find_by(student: lele)
      if lele_profile.nil?
        lele_snaps = StudentKnowledgeSnapshot.where(student: lele).order(:id).to_a
        lele_profile = StudentTutoringProfile.create!(student: lele, campus: lele.campus)

        v1_notes = "入座响应快，语文朗读与背诵表现突出；数学竖式计算遇到连续进位易跳步，适合用“标小进位”口诀提醒。"
        v2_notes = "#{v1_notes} 鼓励时多肯定具体步骤（如“今天进位标得很整齐”），比泛泛表扬效果更好。"
        lele_profile.write_manual_zone!(manual_notes: v1_notes, expected_lock_version: 0, actor: u[:tutor_li], now: at_hour(today - 14.days, 19, 0))
        StudentTutoringProfileRevision.create!(
          campus: lele.campus, student: lele, student_tutoring_profile: lele_profile,
          editor_user: u[:tutor_li], lock_version_before: 0, lock_version_after: 1,
          previous_notes: "", new_notes: v1_notes, change_reason: "期初建立人工固定备注",
          recorded_at: at_hour(today - 14.days, 19, 0)
        )
        lele_profile.write_manual_zone!(manual_notes: v2_notes, expected_lock_version: 1, actor: u[:tutor_li], now: at_hour(today - 3.days, 19, 0))
        StudentTutoringProfileRevision.create!(
          campus: lele.campus, student: lele, student_tutoring_profile: lele_profile,
          editor_user: u[:tutor_li], lock_version_before: 1, lock_version_after: 2,
          previous_notes: v1_notes, new_notes: v2_notes, change_reason: "补充有效正向鼓励话术",
          recorded_at: at_hour(today - 3.days, 19, 0)
        )

        # AI 版本 v1 → 教师提交纠偏 fb_1 → AI 版本 v2 吸收 fb_1 → 教师再提交待吸收纠偏 fb_2
        lele_profile.write_ai_zone!(
          ai_summary: {
            "headline" => "语文基础扎实，数学连续进位与审题节奏需重点巩固",
            "learning_rhythm" => "日均作业用时约 40 分钟，前半段专注度高。",
            "care_tips" => "计算前先提醒标出进位标记。",
            "observations" => [
              { "key" => "obs_pacing_reading", "category" => "learning_rhythm", "title" => "后半段阅读偶有分神", "detail" => "历史两周晚间阅读耗时偏长。" }
            ]
          },
          ai_evidence_refs: [ { "type" => "mistake", "id" => m[:lele_d3_overdue].id, "label" => "两位数乘法连续进位" } ],
          refreshed_at: at_hour(today - 7.days, 20, 0)
        )
        fb_incorporated = StudentProfileFeedback.create!(
          campus: lele.campus, student: lele, student_tutoring_profile: lele_profile,
          submitted_by_user: u[:tutor_li], insight_key: "obs_pacing_reading",
          insight_snapshot: "后半段阅读偶有分神", feedback_type: StudentProfileFeedback::TYPE_RESOLVED,
          correction_note: "近一周调整到桌面整洁后再开始阅读，已基本不再分神。",
          ai_version_at_feedback: 1, recorded_at: at_hour(today - 5.days, 19, 20)
        )

        math_snap_ids = lele_snaps.select { |sn| sn.subject == "数学" }.map(&:id)
        lang_snap_ids = lele_snaps.reject { |sn| sn.subject == "数学" }.map(&:id)
        event_ids = events.map(&:id)

        lele_profile.write_ai_zone!(
          ai_summary: {
            "headline" => "阅读专注度已明显回升，当前核心薄弱点聚焦在两位数乘法连续进位",
            "learning_rhythm" => "数学约 20–24 分钟、语文约 15–18 分钟，整理桌面后可稳定专注。",
            "care_tips" => "优先肯定“标进位”具体动作；英语读题先圈主语与时间词。",
            "window" => { "l2_days" => 28, "l1_days" => 14 },
            "incorporated_feedback_ids" => [ fb_incorporated.id ],
            "observations" => [
              {
                "key" => "obs_carry_math",
                "category" => "error_pattern",
                "title" => "连续进位竖式易漏标进位",
                "detail" => "近 14 天两道乘法错题均出现在十位/百位进位环节，3 天复测曾出现一次回流。",
                "evidence_snapshot_ids" => math_snap_ids,
                "evidence_event_ids" => event_ids,
                "evidence_mistake_ids" => [ m[:lele_pending].id, m[:lele_d3_overdue].id ]
              },
              {
                "key" => "obs_pacing_reading",
                "category" => "learning_rhythm",
                "title" => "阅读与背诵节奏已趋稳定",
                "detail" => "已吸收老师纠偏反馈，古诗默写与生字抄写效率稳步提升。",
                "evidence_snapshot_ids" => lang_snap_ids,
                "evidence_event_ids" => [],
                "evidence_mistake_ids" => [ m[:lele_d7_due].id ]
              }
            ]
          },
          ai_evidence_refs: [
            { "type" => "mistake", "id" => m[:lele_pending].id, "label" => "38×47 竖式进位错题" },
            { "type" => "review_event", "id" => events.last.id, "label" => "3 天档复测回流记录" }
          ],
          refreshed_at: at_hour(today - 1.day, 20, 0)
        )

        StudentProfileFeedback.create!(
          campus: lele.campus, student: lele, student_tutoring_profile: lele_profile,
          submitted_by_user: u[:tutor_li], insight_key: "obs_carry_math",
          insight_snapshot: "连续进位竖式易漏标进位", feedback_type: StudentProfileFeedback::TYPE_SUPPLEMENT,
          correction_note: "今日已改用红笔小字标进位，当场订正准确率明显提高，建议下次综合观察时继续跟踪。",
          ai_version_at_feedback: 2, recorded_at: at_hour(today, 18, 45)
        )
      end

      # 苏沐辰（东门分校活跃画像）
      seed_simple_profile!(
        student: s[:muchen], actor: u[:tutor_zhao],
        manual_notes: "刚从总校转入，理科思维活跃；除法试商遇到偏大时引导他先估算再动笔。",
        headline: "跨校区过渡顺畅，近期重点巩固三位数除以两位数试商调商。",
        reason: "转校后建立东门分校备注", frozen: false
      )
      # 周依依（已到期冻结画像）与何念初（已归档冻结画像）
      seed_simple_profile!(
        student: s[:yiyi], actor: u[:tutor_sun],
        manual_notes: "低年级书写工整，20 以内进位加法需多用凑十法口诀。",
        headline: "历史在托期间习惯良好，档案已随到期日自动冻结为只读。",
        reason: "历史档案备注", frozen: true, frozen_at: at_hour(today - 4.days, 23, 59)
      )
      seed_simple_profile!(
        student: s[:nianchu], actor: u[:tutor_sun],
        manual_notes: "平翘舌音已通过复测通关，性格大方。",
        headline: "学员已归档，三层学情记忆保持只读留存。",
        reason: "历史归档备注", frozen: true, frozen_at: at_hour(today - 10.days, 20, 0)
      )
    end

    def seed_simple_profile!(student:, actor:, manual_notes:, headline:, reason:, frozen:, frozen_at: nil)
      return StudentTutoringProfile.find_by(student: student) if StudentTutoringProfile.exists?(student: student)

      profile = StudentTutoringProfile.create!(student: student, campus: student.campus)
      profile.write_manual_zone!(manual_notes: manual_notes, expected_lock_version: 0, actor: actor, now: at_hour(today - 12.days, 18, 0))
      StudentTutoringProfileRevision.create!(
        campus: student.campus, student: student, student_tutoring_profile: profile,
        editor_user: actor, lock_version_before: 0, lock_version_after: 1,
        previous_notes: "", new_notes: manual_notes, change_reason: reason,
        recorded_at: at_hour(today - 12.days, 18, 0)
      )
      profile.write_ai_zone!(
        ai_summary: { "headline" => headline, "observations" => [] },
        ai_evidence_refs: [],
        refreshed_at: at_hour(today - 5.days, 20, 0)
      )
      profile.freeze_profile!(at: frozen_at || Time.current) if frozen
      profile
    end

    def ensure_extraction!(student:, media_asset:, recorded_date:, status:, extracted_count:, requested_by:, daily_report: nil, daily_report_photo: nil, error_code: nil, error_message: nil, completed_at: nil)
      existing =
        if daily_report_photo.present?
          MistakeExtraction.find_by(daily_report_photo: daily_report_photo)
        else
          MistakeExtraction.find_by(student: student, media_asset: media_asset)
        end
      return existing if existing.present?

      MistakeExtraction.create!(
        campus: student.campus, student: student, media_asset: media_asset,
        daily_report: daily_report, daily_report_photo: daily_report_photo,
        recorded_date: recorded_date, status: status, extracted_count: extracted_count,
        error_code: error_code, error_message: error_message,
        requested_by_user: requested_by, completed_at: completed_at
      )
    end

    def ensure_mistake!(student:, recorded_date:, subject:, question_summary:, knowledge_tags:, cause_diagnosis:, status:, review_stage:, source:, actor:, **attrs)
      existing = MistakeRecord.find_by(student: student, subject: subject, question_summary: question_summary)
      return existing if existing.present?

      MistakeRecord.create!(
        campus: student.campus, student: student, recorded_date: recorded_date,
        grade: student.grade, subject: subject, question_summary: question_summary,
        knowledge_tags: knowledge_tags, cause_diagnosis: cause_diagnosis,
        status: status, status_updated_at: at_hour(recorded_date, 18, 0),
        status_updated_by_user: actor, source: source,
        created_by_user: actor, updated_by_user: actor,
        review_stage: review_stage, next_review_on: attrs[:next_review_on],
        last_reviewed_at: attrs[:last_reviewed_at],
        review_retry_count: attrs[:review_retry_count] || 0,
        mastery_evidence_count: attrs[:mastery_evidence_count] || 0,
        daily_report: attrs[:daily_report], daily_report_photo: attrs[:daily_report_photo],
        mistake_extraction: attrs[:mistake_extraction],
        source_media_asset: attrs[:source_media_asset]
      )
    end

    def ensure_practice_sheet!(student:, title:, practice_date:, status:, source_mistake_ids:, questions:, created_by:, **attrs)
      sheet = PracticeSheet.find_by(student: student, title: title)
      if sheet.nil?
        sheet = PracticeSheet.create!(
          campus: student.campus, student: student, created_by_user: created_by,
          title: title, practice_date: practice_date,
          question_count: [ questions.size, PracticeSheet::MIN_QUESTION_COUNT ].max,
          status: status, source_mistake_ids: source_mistake_ids, questions: questions,
          error_code: attrs[:error_code], error_message: attrs[:error_message],
          completed_at: attrs[:completed_at], published_at: attrs[:published_at],
          published_by_user: attrs[:published_by], mastered_at: attrs[:mastered_at],
          mastered_by_user: attrs[:mastered_by]
        )
      end

      if status == PracticeSheet::STATUS_READY && attrs[:pdf_filename].present? && sheet.pdf_media_asset_id.nil?
        pdf_asset = media_factory.ensure_practice_sheet_pdf!(
          filename: attrs[:pdf_filename], practice_sheet: sheet,
          student: student, questions: questions,
          uploaded_by: created_by, owner_user: attrs[:pdf_owner] || created_by
        )
        sheet.update!(pdf_media_asset: pdf_asset)
      end
      sheet
    end

    def ensure_review_event!(mistake:, batch:, sheet:, operator:, stage_before:, stage_after:, status_before:, status_after:, outcome:, source:, recorded_at:)
      existing = MistakeReviewEvent.find_by(
        mistake_record: mistake, outcome: outcome, source: source,
        stage_before: stage_before, stage_after: stage_after
      )
      return existing if existing.present?

      MistakeReviewEvent.create!(
        campus: mistake.campus, student: mistake.student, mistake_record: mistake,
        mistake_review_batch: batch, practice_sheet: sheet, operator_user: operator,
        stage_before: stage_before, stage_after: stage_after,
        status_before: status_before, status_after: status_after,
        outcome: outcome, source: source, recorded_at: recorded_at
      )
    end

    def ensure_guide_card!(mistake:, status:, trigger_source:, actor:, step1:, step2:, step3:, answer:, **attrs)
      MistakeGuideCard.find_or_create_by!(mistake_record: mistake) do |card|
        card.campus = mistake.campus
        card.student = mistake.student
        card.status = status
        card.prompt_version = MistakeGuideCard::DEFAULT_PROMPT_VERSION
        card.content_hash = Digest::SHA256.hexdigest("#{mistake.subject}|#{mistake.grade}|#{mistake.question_summary}")
        card.trigger_source = trigger_source
        card.step1_focus = step1
        card.step2_hint = step2
        card.step3_mini_check = step3
        card.folded_answer = answer
        card.answer_default_folded = true
        card.fallback_reason = attrs[:fallback_reason]
        card.published_via = attrs[:published_via]
        card.created_by_user = actor
        card.updated_by_user = actor
        card.approved_by_user = status == MistakeGuideCard::STATUS_PUBLISHED ? actor : nil
        card.approved_at = attrs[:approved_at]
        card.generated_at = status == MistakeGuideCard::STATUS_QUEUED ? nil : at_hour(today, 17, 25)
        card.generation_duration_ms = attrs[:duration_ms]
        card.cache_eligible = attrs[:cache_eligible] || false
        card.manually_edited = attrs[:manually_edited] || false
      end
    end

    def demo_variant_questions_settled
      [
        { "index" => 1, "subject" => "数学", "knowledge_tag" => "长度单位换算", "prompt" => "填空：4 米 8 厘米 = （    ）厘米。", "answer" => "408", "explanation" => "4 米 = 400 厘米，400 + 8 = 408 厘米。" },
        { "index" => 2, "subject" => "数学", "knowledge_tag" => "长度单位换算", "prompt" => "比较大小：2 米 5 厘米 ○ 250 厘米。", "answer" => "<", "explanation" => "2 米 5 厘米 = 205 厘米 < 250 厘米。" },
        { "index" => 3, "subject" => "英语", "knowledge_tag" => "第三人称单数变形", "prompt" => "用所给词填空：Tom often ____ (watch) birds in the park.", "answer" => "watches", "explanation" => "主语 Tom 为第三人称单数，watch 以 ch 结尾加 es。" },
        { "index" => 4, "subject" => "数学", "knowledge_tag" => "两位数乘法", "prompt" => "竖式计算：47 × 38 = （    ）。", "answer" => "1786", "explanation" => "47×8=376，47×30=1410，相加得 1786。" },
        { "index" => 5, "subject" => "数学", "knowledge_tag" => "两位数乘法", "prompt" => "竖式计算：54 × 27 = （    ）。", "answer" => "1458", "explanation" => "54×7=378，54×20=1080，相加得 1458。" }
      ]
    end

    def demo_variant_questions_today
      [
        { "index" => 1, "subject" => "数学", "knowledge_tag" => LONG_KNOWLEDGE_TAG, "prompt" => "竖式计算：39 × 46 = （    ）。", "answer" => "1794", "explanation" => "39×6=234，39×40=1560，相加得 1794。" },
        { "index" => 2, "subject" => "数学", "knowledge_tag" => LONG_KNOWLEDGE_TAG, "prompt" => "竖式计算：58 × 29 = （    ）。", "answer" => "1682", "explanation" => "58×9=522，58×20=1160，相加得 1682。" },
        { "index" => 3, "subject" => "数学", "knowledge_tag" => "两位数乘法", "prompt" => "估算并验算：67 × 34 ≈ （    ），精确值（    ）。", "answer" => "2100；2278", "explanation" => "70×30=2100，67×4+67×30=268+2010=2278。" },
        { "index" => 4, "subject" => "语文", "knowledge_tag" => "易混淆形近字辨析", "prompt" => "看拼音写词语：yǎn zòu（      ）、cuì lǜ（      ）。", "answer" => "演奏、翠绿", "explanation" => "注意「奏」下方为「天」。" },
        { "index" => 5, "subject" => "语文", "knowledge_tag" => "易混淆形近字辨析", "prompt" => "选字填空：伴（奏 / 凑）、（翠 / 脆）鸟。", "answer" => "奏、翠", "explanation" => "伴奏指音乐配合，翠鸟指羽毛翠绿的鸟。" }
      ]
    end

    def seed_habit_points_and_badges!
      u = ctx[:users]
      s = ctx[:students]
      dr = ctx[:daily_reports]
      main_rules = ctx.dig(:campuses, :main).habit_point_rules.ordered.index_by(&:label)
      east_rules = ctx.dig(:campuses, :east).habit_point_rules.ordered.index_by(&:label)

      # 陈乐乐（总校，首枚勋章门槛 50 分）：
      # 累计获得 8+12+30+8+5+8 = 71 分（在第 3 笔转介绍奖励时达到 50 分并点亮「高效专注小达人」），
      # 线下核销 25 分后可用余额降至 46 分（低于 50 分门槛），已点亮勋章保持点亮不回收。
      referral_title = "老带新好朋友报名奖励（糖糖）"
      seed_student_habit_ledger_batch!(s[:lele], [
        {
          at: at_hour(today - 14.days, 18, 45),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          daily_report: dr[:lele_d14],
          points_delta: 8,
          title: "每日学情日报达标（高效按时完成作业+5、书写工整卷面整洁+3）",
          rules_snapshot: build_rules_snapshot(main_rules, [ [ "高效按时完成作业", 5 ], [ "书写工整卷面整洁", 3 ] ]),
          operator: u[:tutor_li]
        },
        {
          at: at_hour(today - 10.days, 18, 40),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          points_delta: 12,
          title: "每日学情日报达标（阶段专注与习惯累计加分）",
          rules_snapshot: build_rules_snapshot(main_rules, [ [ "高效按时完成作业", 5 ], [ "书写工整卷面整洁", 3 ], [ "专注坐得住不离座", 2 ], [ "营养晚餐光盘行动", 2 ] ]),
          operator: u[:tutor_li]
        },
        {
          at: at_hour(today - 5.days, 19, 30),
          entry_type: HabitPointLedger::TYPE_REFERRAL_REWARD,
          points_delta: 30,
          title: referral_title,
          rules_snapshot: [ { "label" => "老带新好朋友奖励", "points" => 30 } ],
          operator: u[:brand_owner]
        },
        {
          at: at_hour(today - 3.days, 18, 50),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          daily_report: dr[:lele_d3],
          points_delta: 8,
          title: "每日学情日报达标（高效按时完成作业+5、书写工整卷面整洁+3）",
          rules_snapshot: build_rules_snapshot(main_rules, [ [ "高效按时完成作业", 5 ], [ "书写工整卷面整洁", 3 ] ]),
          operator: u[:tutor_li]
        },
        {
          at: at_hour(today - 2.days, 19, 5),
          entry_type: HabitPointLedger::TYPE_OFFLINE_REDEMPTION,
          points_delta: -25,
          title: "线下兑奖核销：定制护眼直尺文具套装",
          reward_name: "定制护眼直尺文具套装",
          operator: u[:brand_owner]
        },
        {
          at: at_hour(today - 1.day, 18, 35),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          daily_report: dr[:lele_yday],
          points_delta: 5,
          title: "每日学情日报达标（高效按时完成作业+5）",
          rules_snapshot: build_rules_snapshot(main_rules, [ [ "高效按时完成作业", 5 ] ]),
          operator: u[:tutor_li]
        },
        {
          at: at_hour(today, 18, 40),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          daily_report: dr[:lele_today],
          points_delta: 8,
          title: "每日学情日报达标（高效按时完成作业+5、书写工整卷面整洁+3）",
          rules_snapshot: build_rules_snapshot(main_rules, [ [ "高效按时完成作业", 5 ], [ "书写工整卷面整洁", 3 ] ]),
          operator: u[:tutor_li]
        }
      ])

      # 林浩宇（总校，未达首枚勋章门槛）：余额 18 / 累计 18
      seed_student_habit_ledger_batch!(s[:haoyu], [
        {
          at: at_hour(today - 3.days, 18, 30),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          points_delta: 10,
          title: "每日学情日报达标（阶段作业与订正表现）",
          rules_snapshot: build_rules_snapshot(main_rules, [ [ "高效按时完成作业", 5 ], [ "错题当场独立订正", 3 ], [ "专注坐得住不离座", 2 ] ]),
          operator: u[:tutor_li]
        },
        {
          at: at_hour(today, 18, 30),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          daily_report: dr[:haoyu_today],
          points_delta: 8,
          title: "每日学情日报达标（高效按时完成作业+5、书写工整卷面整洁+3）",
          rules_snapshot: build_rules_snapshot(main_rules, [ [ "高效按时完成作业", 5 ], [ "书写工整卷面整洁", 3 ] ]),
          operator: u[:tutor_li]
        }
      ])

      # 苏沐辰（东门分校，首枚勋章门槛 40 分）：
      # 累计 42 分点亮「东门专注启明星」，线下核销 15 分后余额 27 分（低于 40 分），勋章保持点亮。
      seed_student_habit_ledger_batch!(s[:muchen], [
        {
          at: at_hour(today - 12.days, 18, 30),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          points_delta: 20,
          title: "每日学情日报达标（转校初期连续专注表现）",
          rules_snapshot: build_rules_snapshot(east_rules, [ [ "入座即开始作业", 4 ], [ "主动复查错题步骤", 4 ] ]),
          operator: u[:tutor_zhao]
        },
        {
          at: at_hour(today - 6.days, 18, 40),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          points_delta: 22,
          title: "每日学情日报达标（书写规范与自主整理表现）",
          rules_snapshot: build_rules_snapshot(east_rules, [ [ "口算草稿分区清晰", 3 ], [ "桌面文具整理归位", 2 ] ]),
          operator: u[:tutor_zhao]
        },
        {
          at: at_hour(today - 3.days, 19, 10),
          entry_type: HabitPointLedger::TYPE_OFFLINE_REDEMPTION,
          points_delta: -15,
          title: "线下兑奖核销：晨光错题便利贴礼盒",
          reward_name: "晨光错题便利贴礼盒",
          operator: u[:manager_east]
        }
      ])

      # 周依依（已到期学员历史只读留档）：余额 12 / 累计 12
      seed_student_habit_ledger_batch!(s[:yiyi], [
        {
          at: at_hour(today - 7.days, 18, 20),
          entry_type: HabitPointLedger::TYPE_DAILY_REPORT_AWARD,
          daily_report: dr[:yiyi_hist],
          points_delta: 12,
          title: "每日学情日报达标（历史在托书写与拼音表现）",
          rules_snapshot: build_rules_snapshot(main_rules, [ [ "高效按时完成作业", 5 ], [ "书写工整卷面整洁", 3 ], [ "专注坐得住不离座", 2 ], [ "营养晚餐光盘行动", 2 ] ]),
          operator: u[:tutor_sun]
        }
      ])

      ctx[:lele_referral_ledger] = HabitPointLedger.find_by(
        student: s[:lele],
        entry_type: HabitPointLedger::TYPE_REFERRAL_REWARD,
        title: referral_title
      )
    end

    # 按时间顺序幂等写入某学员的演示积分流水并同步余额/累计分与荣誉勋章；
    # 若该学员已有任意流水记录则整体跳过，避免重复执行时破坏开发者手工流水或核销。
    def seed_student_habit_ledger_batch!(student, entries)
      return if HabitPointLedger.exists?(student_id: student.id)

      balance = 0
      total_earned = 0
      campus_badges = student.campus.honor_badges.active.ordered.to_a

      entries.each do |entry|
        delta = entry.fetch(:points_delta)
        balance += delta
        raise ArgumentError, "演示积分流水余额不可为负（#{student.full_name}：#{balance}）" if balance.negative?

        total_earned += delta if delta.positive?
        occurred_at = entry.fetch(:at)

        ledger = HabitPointLedger.create!(
          campus: student.campus,
          student: student,
          daily_report: entry[:daily_report],
          entry_type: entry.fetch(:entry_type),
          points_delta: delta,
          balance_after: balance,
          title: entry.fetch(:title),
          awarded_rules_snapshot: Array(entry[:rules_snapshot]),
          reward_name: entry[:reward_name],
          operator_user: entry.fetch(:operator),
          created_at: occurred_at,
          updated_at: occurred_at
        )

        next unless delta.positive?

        campus_badges.each do |badge|
          next if badge.required_total_points > total_earned

          StudentBadge.find_or_create_by!(student: student, honor_badge: badge) do |sb|
            sb.campus = student.campus
            sb.badge_name_snapshot = badge.name
            sb.badge_icon_key_snapshot = badge.icon_key
            sb.required_total_points_snapshot = badge.required_total_points
            sb.earned_total_points_at_unlock = total_earned
            sb.unlocked_on = occurred_at.to_date
            sb.unlocked_at = occurred_at
            sb.source_ledger = ledger
          end
        end
      end

      student.update!(
        habit_points_balance: balance,
        habit_points_total_earned: total_earned
      )
    end

    def build_rules_snapshot(rules_by_label, pairs)
      pairs.map do |label, points|
        rule = rules_by_label[label]
        if rule.present?
          { "rule_id" => rule.id, "label" => rule.label, "points" => points }
        else
          { "label" => label, "points" => points }
        end
      end
    end

    def seed_growth_reports!
      u = ctx[:users]
      s = ctx[:students]
      early_photo = ctx.dig(:daily_report_photos, "demo_hw_lele_d14_1.png")
      latest_photo = ctx.dig(:daily_report_photos, "demo_hw_lele_today_2.png")

      # 1) 陈乐乐：周度已发送（挂接期初与近期 400×400 田字格书写对比图，家长可见）
      ensure_growth_report!(
        student: s[:lele],
        period_type: GrowthReport::PERIOD_WEEKLY,
        period_start_on: today - 6.days,
        period_end_on: today,
        status: GrowthReport::STATUS_SENT,
        operator: u[:tutor_li],
        sent_by: u[:tutor_li],
        sent_at: at_hour(today, 18, 55),
        early_photo: early_photo,
        latest_photo: latest_photo,
        ai_summary: "本周乐乐到校节奏稳定，入座后能快速开启书面作业；数学两位数乘法竖式进位漏加明显减少，并完成阶段错题巩固通关。对比期初与近期田字格留样，笔画横平竖直度与居中占位进步显著，同时点亮「高效专注小达人」荣誉勋章。",
        ai_advice: "下周建议在家继续坚持“先标进位小数字、再列竖式验算”的习惯，每晚抽查 2 道同类小题并多肯定书写工整的细节。"
      )

      # 2) 陈乐乐：月度待人工确认草稿（家长视角严格不可见，用于验收审阅与确认发送）
      ensure_growth_report!(
        student: s[:lele],
        period_type: GrowthReport::PERIOD_MONTHLY,
        period_start_on: today - 29.days,
        period_end_on: today,
        status: GrowthReport::STATUS_READY_FOR_REVIEW,
        operator: u[:tutor_li],
        early_photo: early_photo,
        latest_photo: latest_photo,
        ai_summary: "本月乐乐整体专注时长与作业完成质量稳步提升，能够配合辅导老师在晚托内完成当场订正并形成 3/7/21 天巩固复测节奏，卷面整洁度较月初有清晰改善。",
        ai_advice: "建议下月重点巩固连续进位乘法与长度单位换算两类易错点，保持每日晚托前先看错题本 5 分钟的良好习惯。"
      )

      # 3) 林浩宇：周度 AI 超时降级（家长视角严格不可见，用于验收降级重试与套用标准模板）
      ensure_growth_report!(
        student: s[:haoyu],
        period_type: GrowthReport::PERIOD_WEEKLY,
        period_start_on: today - 6.days,
        period_end_on: today,
        status: GrowthReport::STATUS_AI_FALLBACK,
        operator: u[:tutor_li],
        ai_fallback_reason: "timeout",
        ai_fallback_message: "AI 生成成长报告评语超时（已达 15 秒上限），请重试生成或直接套用标准模板。",
        used_standard_template: false
      )

      # 4) 周依依：已到期学员历史周度已发送（供乐乐妈妈在已到期只读模式下回看）
      ensure_growth_report!(
        student: s[:yiyi],
        period_type: GrowthReport::PERIOD_WEEKLY,
        period_start_on: today - 13.days,
        period_end_on: today - 7.days,
        status: GrowthReport::STATUS_SENT,
        operator: u[:tutor_sun],
        sent_by: u[:tutor_sun],
        sent_at: at_hour(today - 7.days, 18, 40),
        ai_summary: "历史在托周期内依依拼音拼读熟练、田字格抄写端正认真，能够按步骤完成一年级口算与生字练习，收获阶段习惯积分。",
        ai_advice: "回家后可继续保持每天 15 分钟亲子共读与独立整理书包的习惯。"
      )
    end

    def ensure_growth_report!(student:, period_type:, period_start_on:, period_end_on:, status:, operator:, early_photo: nil, latest_photo: nil, **attrs)
      GrowthReport.find_or_create_by!(
        student: student,
        period_type: period_type,
        period_start_on: period_start_on,
        period_end_on: period_end_on
      ) do |report|
        report.campus = student.campus
        report.status = status
        report.title = "#{student.nickname} · #{GrowthReport.period_label_for(period_type)}（#{period_start_on.strftime('%m-%d')}~#{period_end_on.strftime('%m-%d')}）"
        report.stats_snapshot = GrowthReports::Aggregator.aggregate_stats(
          student: student,
          period_start_on: period_start_on,
          period_end_on: period_end_on
        )
        if early_photo.present?
          report.early_handwriting_photo = early_photo
          report.early_handwriting_media_asset = early_photo.media_asset
          report.early_handwriting_date = early_photo.daily_report&.report_date
        end
        if latest_photo.present?
          report.latest_handwriting_photo = latest_photo
          report.latest_handwriting_media_asset = latest_photo.media_asset
          report.latest_handwriting_date = latest_photo.daily_report&.report_date
        end
        report.ai_summary = attrs[:ai_summary]
        report.ai_advice = attrs[:ai_advice]
        report.ai_fallback_reason = attrs[:ai_fallback_reason]
        report.ai_fallback_message = attrs[:ai_fallback_message]
        report.used_standard_template = attrs[:used_standard_template] || false
        report.operator_user = operator
        report.sent_by_user = attrs[:sent_by]
        report.sent_at = attrs[:sent_at]
      end
    end

    def seed_acquisition_and_trial_passes!
      u = ctx[:users]
      s = ctx[:students]
      campuses = ctx[:campuses]

      scene_lele = Acquisition::LeadAttribution.encode(
        parent_user_id: u[:parent_lele].id,
        student_id: s[:lele].id,
        campus_id: s[:lele].campus_id
      )
      scene_muchen = Acquisition::LeadAttribution.encode(
        parent_user_id: u[:muchen_mom].id,
        student_id: s[:muchen].id,
        campus_id: s[:muchen].campus_id
      )
      scene_xinghe = Acquisition::LeadAttribution.encode(
        parent_user_id: u[:xinghe_dad].id,
        student_id: s[:xinghe].id,
        campus_id: s[:xinghe].campus_id
      )
      ctx[:referral_scenes] = { lele: scene_lele, muchen: scene_muchen }

      # 预置私有太阳码 PNG（确定性 demo_ 文件名，直接复用 WechatGateway::FakeAdapter）
      media_factory.ensure_qrcode!(
        filename: "demo_referral_qr_lele.png",
        scene: scene_lele,
        page: Notifications::WechatNotifier::WORKSPACE_PAGE_PATH,
        uploaded_by: u[:parent_lele],
        owner_user: u[:parent_lele],
        student: s[:lele],
        width: Acquisition::ProgressPosterService::QRCODE_WIDTH_PX
      )
      media_factory.ensure_qrcode!(
        filename: "demo_referral_qr_muchen.png",
        scene: scene_muchen,
        page: Notifications::WechatNotifier::WORKSPACE_PAGE_PATH,
        uploaded_by: u[:muchen_mom],
        owner_user: u[:muchen_mom],
        student: s[:muchen],
        width: Acquisition::ProgressPosterService::QRCODE_WIDTH_PX
      )

      # 5 位访客账号（UserRole 仅允许 ASSIGNABLE_ROLES，访客必须传 roles: []）
      g8801 = ensure_user!(phone_number: "13900008801", display_name: "林女士", active_role: User::GUEST, roles: [])
      g8802 = ensure_user!(phone_number: "13900008802", display_name: "周先生", active_role: User::GUEST, roles: [])
      g8803 = ensure_user!(phone_number: "13900008803", display_name: "吴女士", active_role: User::GUEST, roles: [])
      g8804 = ensure_user!(phone_number: "13900008804", display_name: "郑女士", active_role: User::GUEST, roles: [])
      g8805 = ensure_user!(phone_number: "13900008805", display_name: "徐先生", active_role: User::GUEST, roles: [])

      # 1) 13900008801：2/2 配额已用尽，归因乐乐妈妈（总校），含 2 成功 + 1 失败诊断（失败退配额）
      lead_8801 = ensure_guest_lead!(
        phone_number: "13900008801",
        user: g8801,
        referrer_parent: u[:parent_lele],
        referrer_student: s[:lele],
        referrer_campus: campuses[:main],
        referrer_relation_label: "妈妈",
        referral_code: scene_lele,
        first_referred_at: at_hour(today - 3.days, 20, 0),
        diagnosis_used_count: 2,
        latest_grade: 3,
        latest_subject: "语文",
        latest_weak_points_summary: "三年级语文、形近字辨析、审题漏字检查",
        last_diagnosed_at: at_hour(today - 1.day, 20, 25),
        authorized_at: at_hour(today - 3.days, 20, 0)
      )
      ensure_guest_diagnosis!(
        lead: lead_8801,
        user: g8801,
        filename: "demo_guest_diag_8801_1.png",
        variant: 1,
        status: GuestDiagnosis::STATUS_SUCCEEDED,
        child_grade: 3,
        subject: "数学",
        weak_knowledge_points: [ "三年级数学", "竖式进位计算", "审题画图习惯" ],
        mistake_summary: "两位数乘法竖式十位漏加个位进位数字，导致结果偏小。",
        cause_analysis: "核心并非知识点未学懂，而是计算时未随手标记进位小数字、缺少逆运算验算习惯。",
        home_guidance: "建议每天先完成 5 分钟标进位竖式热身，读题时圈出关键限定词后再列式。",
        created_at: at_hour(today - 3.days, 20, 10),
        completed_at: at_hour(today - 3.days, 20, 10) + 12.seconds
      )
      ensure_guest_diagnosis!(
        lead: lead_8801,
        user: g8801,
        filename: "demo_guest_diag_8801_2.png",
        variant: 2,
        status: GuestDiagnosis::STATUS_SUCCEEDED,
        child_grade: 3,
        subject: "语文",
        weak_knowledge_points: [ "三年级语文", "形近字辨析", "审题漏字检查" ],
        mistake_summary: "看拼音写词语出现偏旁混淆，句子仿写末尾遗漏标点。",
        cause_analysis: "书写节奏偏快且完成后缺少通读指读复查步骤。",
        home_guidance: "建议写完后预留 3 分钟指读复查，用彩笔圈出易错偏旁巩固记忆。",
        created_at: at_hour(today - 1.day, 20, 20),
        completed_at: at_hour(today - 1.day, 20, 20) + 10.seconds
      )
      ensure_guest_diagnosis!(
        lead: lead_8801,
        user: g8801,
        filename: "demo_guest_diag_8801_3.png",
        variant: 3,
        status: GuestDiagnosis::STATUS_FAILED,
        child_grade: 3,
        error_code: "ai_timeout",
        error_message: "AI 诊断响应超过 15 秒超时，本次未扣减免费配额，请重新拍照或稍后再试。",
        created_at: at_hour(today - 2.days, 20, 15),
        completed_at: at_hour(today - 2.days, 20, 15) + 15.seconds
      )

      # 2) 13900008802：1/2 剩余，归因沐辰妈妈（东门分校）
      lead_8802 = ensure_guest_lead!(
        phone_number: "13900008802",
        user: g8802,
        referrer_parent: u[:muchen_mom],
        referrer_student: s[:muchen],
        referrer_campus: campuses[:east],
        referrer_relation_label: "妈妈",
        referral_code: scene_muchen,
        first_referred_at: at_hour(today - 4.days, 19, 30),
        diagnosis_used_count: 1,
        latest_grade: 4,
        latest_subject: "数学",
        latest_weak_points_summary: "四年级数学、三位数除以两位数、试商调整",
        last_diagnosed_at: at_hour(today - 4.days, 19, 35),
        authorized_at: at_hour(today - 4.days, 19, 30)
      )
      ensure_guest_diagnosis!(
        lead: lead_8802,
        user: g8802,
        filename: "demo_guest_diag_8802_1.png",
        variant: 4,
        status: GuestDiagnosis::STATUS_SUCCEEDED,
        child_grade: 4,
        subject: "数学",
        weak_knowledge_points: [ "四年级数学", "三位数除以两位数", "试商调整" ],
        mistake_summary: "除数接近整十数时初商偏大，未及时调小导致余数计算出错。",
        cause_analysis: "草稿区估算步骤偏少，缺少“余数必须小于除数”的即时校验习惯。",
        home_guidance: "建议引导学员先写出估算试商过程，再养成每题核对余数大小的习惯。",
        created_at: at_hour(today - 4.days, 19, 35),
        completed_at: at_hour(today - 4.days, 19, 35) + 11.seconds
      )

      # 3) 13900008803：1/2 剩余，归因乐乐妈妈（总校），试托体验卡已报名转化
      lead_8803 = ensure_guest_lead!(
        phone_number: "13900008803",
        user: g8803,
        referrer_parent: u[:parent_lele],
        referrer_student: s[:lele],
        referrer_campus: campuses[:main],
        referrer_relation_label: "妈妈",
        referral_code: scene_lele,
        first_referred_at: at_hour(today - 8.days, 18, 50),
        diagnosis_used_count: 1,
        latest_grade: 3,
        latest_subject: "英语",
        latest_weak_points_summary: "三年级英语、自然拼读记忆、书写占格",
        last_diagnosed_at: at_hour(today - 8.days, 18, 55),
        authorized_at: at_hour(today - 8.days, 18, 50)
      )
      ensure_guest_diagnosis!(
        lead: lead_8803,
        user: g8803,
        filename: "demo_guest_diag_8803_1.png",
        variant: 5,
        status: GuestDiagnosis::STATUS_SUCCEEDED,
        child_grade: 3,
        subject: "英语",
        weak_knowledge_points: [ "三年级英语", "自然拼读记忆", "书写占格" ],
        mistake_summary: "单词拼写字母顺序偶有颠倒，四线三格字母占格不够稳定。",
        cause_analysis: "机械抄写偏多，尚未结合读音分音节记忆与规范占格检查。",
        home_guidance: "建议每天朗读 5 分钟并按音节拼读拼写，完成后核对四线三格上下线。",
        created_at: at_hour(today - 8.days, 18, 55),
        completed_at: at_hour(today - 8.days, 18, 55) + 9.seconds
      )

      # 4) 13900008804：1/2 剩余，自然流量无推荐人（仅品牌负责人可见，用于隔离验收）
      lead_8804 = ensure_guest_lead!(
        phone_number: "13900008804",
        user: g8804,
        diagnosis_used_count: 1,
        latest_grade: 2,
        latest_subject: "数学",
        latest_weak_points_summary: "二年级数学、退位减法、口算粗心",
        last_diagnosed_at: at_hour(today - 1.day, 15, 40),
        authorized_at: at_hour(today - 1.day, 15, 35)
      )
      ensure_guest_diagnosis!(
        lead: lead_8804,
        user: g8804,
        filename: "demo_guest_diag_8804_1.png",
        variant: 0,
        status: GuestDiagnosis::STATUS_SUCCEEDED,
        child_grade: 2,
        subject: "数学",
        weak_knowledge_points: [ "二年级数学", "退位减法", "口算粗心" ],
        mistake_summary: "100 以内两位数退位减法个位借位后十位忘记减 1。",
        cause_analysis: "竖式上方未点退位点，连续口算时注意力略有分散。",
        home_guidance: "建议每题借位后及时标出退位点，并用加法反向验算结果。",
        created_at: at_hour(today - 1.day, 15, 40),
        completed_at: at_hour(today - 1.day, 15, 40) + 10.seconds
      )

      # 5) 13900008805：0/2 已用（仅授权未诊断），归因星禾爸爸（东门分校）
      ensure_guest_lead!(
        phone_number: "13900008805",
        user: g8805,
        referrer_parent: u[:xinghe_dad],
        referrer_student: s[:xinghe],
        referrer_campus: campuses[:east],
        referrer_relation_label: "爸爸",
        referral_code: scene_xinghe,
        first_referred_at: at_hour(today, 11, 20),
        diagnosis_used_count: 0,
        authorized_at: at_hour(today, 11, 20)
      )

      # 3 张试托体验卡（覆盖 issued / redeemed / converted 全部状态）
      ensure_trial_pass!(
        code: TRIAL_PASS_CODE_ISSUED,
        lead: lead_8801,
        user: g8801,
        campus: campuses[:main],
        child_nickname: "小宇",
        school_name: "实验小学",
        grade: 3,
        planned_visit_date: today + 2.days,
        status: TrialPass::STATUS_ISSUED
      )
      ensure_trial_pass!(
        code: TRIAL_PASS_CODE_REDEEMED,
        lead: lead_8802,
        user: g8802,
        campus: campuses[:east],
        child_nickname: "朵朵",
        school_name: "光明小学",
        grade: 4,
        planned_visit_date: today - 1.day,
        status: TrialPass::STATUS_REDEEMED,
        redeemed_at: at_hour(today - 1.day, 17, 20),
        redeemed_by_user: u[:manager_east]
      )
      ensure_trial_pass!(
        code: TRIAL_PASS_CODE_CONVERTED,
        lead: lead_8803,
        user: g8803,
        campus: campuses[:main],
        child_nickname: "糖糖",
        school_name: "实验小学",
        grade: 3,
        planned_visit_date: today - 6.days,
        status: TrialPass::STATUS_CONVERTED,
        redeemed_at: at_hour(today - 6.days, 17, 10),
        redeemed_by_user: u[:brand_owner],
        converted_at: at_hour(today - 5.days, 19, 30),
        converted_by_user: u[:brand_owner],
        reward_extend_days: TrialPass::DEFAULT_REFERRAL_EXTEND_DAYS,
        reward_habit_points: 30,
        reward_student_expires_on_after: s[:lele].care_expires_on,
        reward_habit_point_ledger: ctx[:lele_referral_ledger],
        reward_note: "已为乐乐顺延托管 #{TrialPass::DEFAULT_REFERRAL_EXTEND_DAYS} 天（新到期日 #{s[:lele].care_expires_on.iso8601}），赠送 30 习惯积分"
      )
    end

    def ensure_guest_lead!(phone_number:, user:, diagnosis_used_count:, authorized_at:, **attrs)
      normalized = User.normalize_phone(phone_number)
      if normalized == RESERVED_CLEAN_GUEST_PHONE
        raise ArgumentError, "预留的干净访客手机号 #{RESERVED_CLEAN_GUEST_PHONE} 严禁写入 GuestLead"
      end

      GuestLead.find_or_create_by!(phone_number: normalized) do |lead|
        lead.user = user
        lead.referrer_parent_user = attrs[:referrer_parent]
        lead.referrer_student = attrs[:referrer_student]
        lead.referrer_campus = attrs[:referrer_campus]
        lead.referrer_relation_label = attrs[:referrer_relation_label]
        lead.referral_code = attrs[:referral_code]
        lead.first_referred_at = attrs[:first_referred_at]
        lead.diagnosis_used_count = diagnosis_used_count
        lead.diagnosis_quota_limit = GuestLead::FREE_DIAGNOSIS_QUOTA
        lead.latest_grade = attrs[:latest_grade]
        lead.latest_subject = attrs[:latest_subject]
        lead.latest_weak_points_summary = attrs[:latest_weak_points_summary]
        lead.last_diagnosed_at = attrs[:last_diagnosed_at]
        lead.authorized_at = authorized_at
      end
    end

    def ensure_guest_diagnosis!(lead:, user:, filename:, variant:, status:, child_grade:, created_at:, completed_at:, **attrs)
      asset = media_factory.ensure_png!(
        filename: filename,
        category: "guest_diagnosis",
        uploaded_by: user,
        owner_user: user,
        student: nil,
        campus: nil,
        theme: :mistake,
        variant: variant
      )
      GuestDiagnosis.find_or_create_by!(guest_lead: lead, media_asset: asset) do |diag|
        diag.user = user
        diag.phone_number = lead.phone_number
        diag.status = status
        diag.child_grade = child_grade
        diag.subject = attrs[:subject]
        diag.weak_knowledge_points = Array(attrs[:weak_knowledge_points])
        diag.mistake_summary = attrs[:mistake_summary]
        diag.cause_analysis = attrs[:cause_analysis]
        diag.home_guidance = attrs[:home_guidance]
        diag.error_code = attrs[:error_code]
        diag.error_message = attrs[:error_message]
        diag.created_at = created_at
        diag.updated_at = completed_at || created_at
        diag.completed_at = completed_at
        Acquisition::LeadAttribution.snapshot_attributes(lead).each { |k, v| diag.public_send("#{k}=", v) }
      end
    end

    def ensure_trial_pass!(code:, lead:, user:, campus:, child_nickname:, school_name:, grade:, planned_visit_date:, status:, **attrs)
      TrialPass.find_or_create_by!(code: code) do |pass|
        pass.guest_lead = lead
        pass.user = user
        pass.phone_number = lead.phone_number
        pass.campus = campus
        pass.child_nickname = child_nickname
        pass.school_name = school_name
        pass.grade = grade
        pass.planned_visit_date = planned_visit_date
        pass.status = status
        pass.redeemed_at = attrs[:redeemed_at]
        pass.redeemed_by_user = attrs[:redeemed_by_user]
        pass.converted_at = attrs[:converted_at]
        pass.converted_by_user = attrs[:converted_by_user]
        pass.reward_extend_days = attrs[:reward_extend_days] || 0
        pass.reward_habit_points = attrs[:reward_habit_points] || 0
        pass.reward_student_expires_on_after = attrs[:reward_student_expires_on_after]
        pass.reward_habit_point_ledger = attrs[:reward_habit_point_ledger]
        pass.reward_note = attrs[:reward_note]
        Acquisition::LeadAttribution.snapshot_attributes(lead, include_code: true).each { |k, v| pass.public_send("#{k}=", v) }
      end
    end

    def build_summary
      conn = ActiveRecord::Base.connection
      counts = SEEDED_TABLES.each_with_object({}) do |table, map|
        map[table] = conn.select_value("SELECT COUNT(*) FROM #{conn.quote_table_name(table)}").to_i
      end
      storage_counts = %w[active_storage_blobs active_storage_attachments user_sessions].each_with_object({}) do |table, map|
        map[table] = conn.select_value("SELECT COUNT(*) FROM #{conn.quote_table_name(table)}").to_i
      end
      {
        today: today,
        counts: counts,
        storage_counts: storage_counts,
        invitations: {
          lele_family: INVITE_TOKEN_LELE,
          full_family: INVITE_TOKEN_FULL_FAMILY,
          unbound_primary: INVITE_TOKEN_UNBOUND
        },
        trial_passes: {
          issued: TRIAL_PASS_CODE_ISSUED,
          redeemed: TRIAL_PASS_CODE_REDEEMED,
          converted: TRIAL_PASS_CODE_CONVERTED
        },
        referral_scenes: ctx[:referral_scenes] || {},
        clean_guest_phone: RESERVED_CLEAN_GUEST_PHONE,
        long_care_group_name: LONG_CARE_GROUP_NAME,
        empty_care_group_name: EMPTY_CARE_GROUP_NAME,
        long_knowledge_tag: LONG_KNOWLEDGE_TAG
      }
    end
  end
end
