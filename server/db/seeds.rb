# Local development seed accounts matching WeChat DevTools mock login buttons.
# Safe to run repeatedly (idempotent).
if Rails.env.development?
  manager_tutor_parent = User.find_or_create_by!(phone_number: "13800000001") do |u|
    u.display_name = "王店长"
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
end
