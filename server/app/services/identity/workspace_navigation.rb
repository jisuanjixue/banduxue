module Identity
  # Single source of truth for Variant A role labels and 4-Tab navigation structure.
  # Keeps client navigation definitions synchronized with docs/agents/ui-standards.md.
  class WorkspaceNavigation
    ROLE_METADATA = {
      User::MANAGER => {
        role: User::MANAGER,
        # 角色展示文案统一使用「管理员」（内部角色键名仍保持 User::MANAGER / "manager"）
        title: "管理员",
        header_title: "管理员工作台",
        default_display_name: "校区管理员",
        pill_label: "管理员视角",
        description: "管理校区、日校班级、晚托组、学员续期与试托线索",
        default_tab: "dashboard",
        tabs: [
          { key: "dashboard", label: "督办看板", icon: "shield" },
          { key: "students", label: "学员续期", icon: "users" },
          { key: "leads", label: "试托线索", icon: "sparkles" },
          { key: "org", label: "校区组织", icon: "building" }
        ]
      },
      User::TUTOR => {
        role: User::TUTOR,
        title: "辅导老师",
        header_title: "辅导老师工作台",
        default_display_name: "辅导老师",
        pill_label: "老师视角",
        description: "接校签到、日校班级共享作业、30秒AI日报与错题巩固",
        default_tab: "roster",
        tabs: [
          { key: "roster", label: "接校日报", icon: "check" },
          { key: "homework", label: "班级作业", icon: "bookOpen" },
          { key: "mistakes", label: "错题巩固", icon: "printer" },
          { key: "profile", label: "切换视角", icon: "users" }
        ]
      },
      User::PARENT => {
        role: User::PARENT,
        title: "家长",
        header_title: "家长学情档案",
        default_display_name: "学员家长",
        pill_label: "家长视角",
        description: "查收每日学情日报、个人错题档案、习惯积分与邀请家人",
        default_tab: "daily",
        tabs: [
          { key: "daily", label: "今日学情", icon: "fileText" },
          { key: "mistakes", label: "错题档案", icon: "bookOpen" },
          { key: "growth", label: "成长积分", icon: "award" },
          { key: "family", label: "家人与邀请", icon: "users" }
        ]
      },
      User::GUEST => {
        role: User::GUEST,
        title: "访客",
        header_title: "伴读学 · 访客体验",
        default_display_name: "访客家长",
        pill_label: "访客体验",
        description: "未报名潜客体验页：免费2次拍照AI访客诊断与试托体验卡",
        default_tab: "guest_landing",
        tabs: []
      }
    }.freeze

    def self.for_role(role)
      ROLE_METADATA.fetch(role.to_s, ROLE_METADATA[User::GUEST])
    end

    def self.role_cards_for(roles)
      Array(roles).map do |role|
        meta = for_role(role)
        {
          role: meta[:role],
          title: meta[:title],
          pill_label: meta[:pill_label],
          description: meta[:description]
        }
      end
    end
  end
end
