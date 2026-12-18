# Local development seed accounts matching WeChat DevTools mock login buttons.
# Safe to run repeatedly (idempotent).
if Rails.env.development?
  manager_tutor_parent = User.find_or_create_by!(phone_number: "13800000001") do |u|
    u.display_name = "王管理员"
    u.active_role = User::MANAGER
  end
  [ User::MANAGER, User::TUTOR, User::PARENT ].each do |role|
    manager_tutor_parent.user_roles.find_or_create_by!(role: role) { |r| r.active = true }
  end

  tutor_user = User.find_or_create_by!(phone_number: "13800000002") do |u|
    u.display_name = "李辅导老师"
    u.active_role = User::TUTOR
  end
  tutor_user.user_roles.find_or_create_by!(role: User::TUTOR) { |r| r.active = true }

  parent_user = User.find_or_create_by!(phone_number: "13800000003") do |u|
    u.display_name = "乐乐妈妈"
    u.active_role = User::PARENT
  end
  parent_user.user_roles.find_or_create_by!(role: User::PARENT) { |r| r.active = true }

  campus = Campus.find_or_create_by!(name: "实验小学南门总校") do |c|
    c.address = "文教路 88 号二楼"
    c.contact_phone = "13800000001"
    c.status = "open"
  end

  campus.school_classes.find_or_create_by!(school_name: "实验小学", grade: 1, class_number: 3)
  campus.school_classes.find_or_create_by!(school_name: "实验小学", grade: 3, class_number: 2)

  group_low = campus.care_groups.find_or_create_by!(name: "低年级习惯组") do |g|
    g.grade_band_description = "1-2年级（专注坐姿、书写规范与口算习惯）"
  end
  group_mid = campus.care_groups.find_or_create_by!(name: "中高年级提效组") do |g|
    g.grade_band_description = "3-6年级（分科作业计时与错题当场订正）"
  end

  unless TutorAssignment.exists?(campus: campus, phone_number: manager_tutor_parent.phone_number)
    Organization::TutorWhitelistManager.create!(
      campus: campus,
      tutor_name: manager_tutor_parent.display_name,
      phone_number: manager_tutor_parent.phone_number,
      care_group: group_low
    )
  end

  unless TutorAssignment.exists?(campus: campus, phone_number: tutor_user.phone_number)
    Organization::TutorWhitelistManager.create!(
      campus: campus,
      tutor_name: tutor_user.display_name,
      phone_number: tutor_user.phone_number,
      care_group: group_mid
    )
  end

  group_low.update!(lead_tutor_user: manager_tutor_parent) if group_low.lead_tutor_user_id != manager_tutor_parent.id
  group_mid.update!(lead_tutor_user: tutor_user) if group_mid.lead_tutor_user_id != tutor_user.id

  class_low = campus.school_classes.find_by!(school_name: "实验小学", grade: 1, class_number: 3)
  class_mid = campus.school_classes.find_by!(school_name: "实验小学", grade: 3, class_number: 2)

  Student.find_or_create_by!(campus: campus, full_name: "陈乐乐") do |s|
    s.nickname = "乐乐"
    s.grade = 3
    s.school_class = class_mid
    s.care_group = group_mid
    s.care_expires_on = Date.current + 20.days
  end

  Student.find_or_create_by!(campus: campus, full_name: "林浩宇") do |s|
    s.nickname = "浩宇"
    s.grade = 3
    s.school_class = class_mid
    s.care_group = group_mid
    s.care_expires_on = Date.current + 3.days
  end

  stu_yiyi = Student.find_or_create_by!(campus: campus, full_name: "周依依") do |s|
    s.nickname = "依依"
    s.grade = 1
    s.school_class = class_low
    s.care_group = group_low
    s.care_expires_on = Date.current - 4.days
  end

  stu_lele = Student.find_by!(campus: campus, full_name: "陈乐乐")
  [ stu_lele, stu_yiyi ].each do |student|
    ParentStudentBinding.find_or_create_by!(student: student, user: parent_user) do |b|
      b.relation_label = "妈妈"
      b.is_primary = true
      b.invited_by_user = manager_tutor_parent
    end
  end

  today_list = SchoolHomeworkList.find_or_create_by!(school_class: class_mid, homework_date: Date.current) do |list|
    list.campus = campus
    list.created_by_user = tutor_user
    list.updated_by_user = tutor_user
  end
  if today_list.homework_items.empty?
    today_list.homework_items.create!([
      {
        subject: "数学",
        title: "课本 P42 两位数乘两位数竖式计算第 1-8 题",
        estimated_minutes: 20,
        position: 1,
        source: HomeworkItem::SOURCE_MANUAL,
        created_by_user: tutor_user
      },
      {
        subject: "语文",
        title: "第六单元生字词抄写 2 遍并默写古诗《望天门山》",
        estimated_minutes: 20,
        position: 2,
        source: HomeworkItem::SOURCE_MANUAL,
        created_by_user: tutor_user
      }
    ])
  end

  if campus.habit_point_rules.empty?
    campus.habit_point_rules.create!([
      { label: "高效按时完成作业", points: 5, position: 1 },
      { label: "书写工整卷面整洁", points: 3, position: 2 },
      { label: "错题当场独立订正", points: 3, position: 3 },
      { label: "专注坐得住不离座", points: 2, position: 4 },
      { label: "营养晚餐光盘行动", points: 2, position: 5 }
    ])
  end

  if campus.honor_badges.empty?
    campus.honor_badges.create!([
      { name: "高效专注小达人", icon_key: "sparkles", required_total_points: 50, description: "累计获得 50 习惯积分", position: 1 },
      { name: "卷面书法进步星", icon_key: "bookOpen", required_total_points: 100, description: "累计获得 100 习惯积分", position: 2 },
      { name: "错题清零小博士", icon_key: "shield", required_total_points: 150, description: "累计获得 150 习惯积分", position: 3 },
      { name: "自律晚托小榜样", icon_key: "award", required_total_points: 220, description: "累计获得 220 习惯积分", position: 4 }
    ])
  end
end
