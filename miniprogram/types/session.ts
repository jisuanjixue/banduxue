export type UserRoleKey = "manager" | "tutor" | "parent" | "guest";

export type IconName =
  | "bookOpen"
  | "check"
  | "clock"
  | "camera"
  | "mic"
  | "sparkles"
  | "alert"
  | "printer"
  | "award"
  | "share"
  | "users"
  | "building"
  | "shield"
  | "chevronLeft"
  | "chevronRight"
  | "plus"
  | "close"
  | "refresh"
  | "fileText"
  | "heart"
  | "moreHorizontal"
  | "chevronDown"
  | "sliders"
  | "edit"
  | "trash"
  | "ticket"
  | "star"
  | "checkCircle";

export interface TabItem {
  key: string;
  label: string;
  icon: IconName;
}

export interface RoleOption {
  role: UserRoleKey;
  title: string;
  pill_label: string;
  description: string;
}

export interface SessionUser {
  id: number;
  phone_number: string;
  masked_phone: string;
  display_name: string;
  available_roles: UserRoleKey[];
  role_options: RoleOption[];
  active_role: UserRoleKey;
  active_role_label: string;
  can_switch_roles: boolean;
}

export interface WorkspaceNavigation {
  role: UserRoleKey;
  header_title?: string;
  pill_label: string;
  default_tab: string;
  tabs: TabItem[];
}

export interface SessionPayload {
  token?: string;
  expires_at: string;
  user: SessionUser;
  workspace_navigation: WorkspaceNavigation;
}

export interface WorkspacePayload {
  role: UserRoleKey;
  title: string;
  pill_label: string;
  default_tab: string;
  tabs: TabItem[];
  operator: {
    id: number;
    display_name: string;
    masked_phone: string;
  };
}

export interface ApiErrorPayload {
  code: string;
  message: string;
  details?: Record<string, unknown>;
}
