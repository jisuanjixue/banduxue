export type StudentLifecycleStatus = "in_care" | "expired" | "archived";

export interface StudentItem {
  id: number;
  campus_id: number;
  campus_name: string;
  school_class_id: number;
  school_class_name: string;
  care_group_id: number;
  care_group_name: string;
  full_name: string;
  nickname: string;
  grade: number;
  care_expires_on: string;
  lifecycle_status: StudentLifecycleStatus;
  lifecycle_label: string;
  days_until_expiry: number;
  expiring_soon: boolean;
  archived_at: string | null;
  bound_parent_count: number;
  max_parents: number;
  has_primary_parent: boolean;
  habit_points_balance?: number;
  habit_points_total_earned?: number;
}

export interface ManagerStudentsSummary {
  total_count: number;
  in_care_count: number;
  expired_count: number;
  archived_count: number;
  expiring_soon_count: number;
}

export interface ManagerStudentsPayload {
  students: StudentItem[];
  expiring_soon_students: StudentItem[];
  summary: ManagerStudentsSummary;
}

export interface TutorStudentsPayload {
  students: StudentItem[];
  expiring_soon_students: StudentItem[];
}

export interface StudentUpsertPayload {
  campus_id: number;
  school_class_id: number;
  care_group_id: number;
  full_name: string;
  nickname: string;
  grade: number;
  care_expires_on: string;
}

export interface StudentFilterParams {
  campus_id?: number;
  care_group_id?: number;
  school_class_id?: number;
  lifecycle_status?: StudentLifecycleStatus;
  expiring_soon?: boolean;
}
