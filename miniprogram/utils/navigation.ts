import { UserRoleKey } from "../types/session";

const ROLE_DISPLAY_TITLES: Record<UserRoleKey, string> = {
  manager: "店长工作台",
  tutor: "辅导老师工作台",
  parent: "家长学情档案",
  guest: "伴读学 · 访客体验"
};

export function getRoleDisplayTitle(role: UserRoleKey): string {
  return ROLE_DISPLAY_TITLES[role];
}
