import { UserRoleKey, WorkspaceNavigation } from "../types/session";

// Locked Variant A 4-Tab map per role (mirroring docs/agents/ui-standards.md).
export const VARIANT_A_NAVIGATION: Record<UserRoleKey, WorkspaceNavigation> = {
  manager: {
    role: "manager",
    pill_label: "店长视角",
    default_tab: "dashboard",
    tabs: [
      { key: "dashboard", label: "督办看板", icon: "shield" },
      { key: "students", label: "学员续期", icon: "users" },
      { key: "leads", label: "试托线索", icon: "sparkles" },
      { key: "org", label: "校区组织", icon: "building" }
    ]
  },
  tutor: {
    role: "tutor",
    pill_label: "老师视角",
    default_tab: "roster",
    tabs: [
      { key: "roster", label: "接校日报", icon: "check" },
      { key: "homework", label: "班级作业", icon: "bookOpen" },
      { key: "mistakes", label: "错题巩固", icon: "printer" },
      { key: "profile", label: "切换视角", icon: "users" }
    ]
  },
  parent: {
    role: "parent",
    pill_label: "家长视角",
    default_tab: "daily",
    tabs: [
      { key: "daily", label: "今日学情", icon: "fileText" },
      { key: "mistakes", label: "错题档案", icon: "bookOpen" },
      { key: "growth", label: "成长积分", icon: "award" },
      { key: "family", label: "家人与邀请", icon: "users" }
    ]
  },
  guest: {
    role: "guest",
    pill_label: "访客体验",
    default_tab: "guest_landing",
    tabs: []
  }
};

export function getRoleDisplayTitle(role: UserRoleKey): string {
  switch (role) {
    case "manager":
      return "店长工作台";
    case "tutor":
      return "辅导老师工作台";
    case "parent":
      return "家长学情档案";
    case "guest":
      return "伴读学 · 访客体验";
  }
}
