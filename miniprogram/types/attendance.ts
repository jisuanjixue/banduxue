import { StudentItem } from "./student";

import { PinnedNextDayNote } from "./daily-report";

export type AttendanceStatusKey = "pending" | "leave" | "arrived" | "departed";

export interface AttendanceShareCard {
  title: string;
  summary: string;
  path: string;
}

export interface LeaveRequestItem {
  id: number;
  student_id: number;
  attendance_date: string;
  reason: string;
  status: "active" | "cancelled";
  requested_by_user_id: number;
  requested_by_name: string | null;
  cancelled_by_user_id: number | null;
  cancelled_by_name: string | null;
  cancelled_at: string | null;
  created_at: string;
}

export interface AttendanceTimelineEvent {
  id: string;
  key: "leave_submitted" | "leave_cancelled" | "arrived" | "departed";
  title: string;
  occurred_at: string;
  time_label: string;
  detail: string;
  actor_name: string | null;
  tone: "gray" | "amber" | "green";
}

export interface ParentAttendancePayload {
  student: {
    id: number;
    full_name: string;
    nickname: string;
    grade: number;
    campus_id: number;
    campus_name: string;
    school_class_name: string;
    care_group_id: number;
    care_group_name: string;
    lifecycle_status: "in_care" | "expired" | "archived";
    lifecycle_label: string;
    care_expires_on: string;
  };
  attendance_date: string;
  status: AttendanceStatusKey;
  status_label: string;
  can_submit_leave: boolean;
  can_cancel_leave: boolean;
  leave_request: LeaveRequestItem | null;
  attendance: {
    arrived_at: string | null;
    arrived_time_label: string | null;
    arrived_by_user_id: number | null;
    arrived_by_name: string | null;
    arrived_is_cross_group: boolean;
    departed_at: string | null;
    departed_time_label: string | null;
    departed_by_user_id: number | null;
    departed_by_name: string | null;
    departed_is_cross_group: boolean;
  };
  timeline: AttendanceTimelineEvent[];
}

export interface ParentLeaveActionPayload {
  leave_request: LeaveRequestItem;
  attendance_summary: ParentAttendancePayload;
}

export interface TutorAvailableCareGroup {
  id: number;
  name: string;
  campus_id: number;
  campus_name: string;
  is_own_group: boolean;
}

export interface TutorSelectedCareGroup extends TutorAvailableCareGroup {
  grade_band_description: string;
  is_cross_group_cover: boolean;
}

export interface TutorRosterItem {
  student_id: number;
  full_name: string;
  nickname: string;
  grade: number;
  campus_id: number;
  campus_name: string;
  school_class_id: number;
  school_class_name: string;
  care_group_id: number;
  care_group_name: string;
  care_expires_on: string;
  days_until_expiry: number;
  expiring_soon: boolean;
  bound_parent_count: number;
  max_parents: number;
  has_primary_parent: boolean;
  attendance_date: string;
  status: AttendanceStatusKey;
  status_label: string;
  daily_report_id?: number | null;
  daily_report_status?: string | null;
  daily_report_status_label?: string;
  daily_report_read?: boolean;
  daily_report_first_read_by_label?: string | null;
  daily_report_first_read_time_label?: string | null;
  daily_report_reaction?: string | null;
  daily_report_reacted_by_label?: string | null;
  pinned_next_day_note?: PinnedNextDayNote | null;
  leave_request_id: number | null;
  leave_reason: string | null;
  leave_requested_by_name: string | null;
  arrived_at: string | null;
  arrived_time_label: string | null;
  arrived_by_user_id: number | null;
  arrived_by_name: string | null;
  arrived_is_cross_group: boolean;
  departed_at: string | null;
  departed_time_label: string | null;
  departed_by_user_id: number | null;
  departed_by_name: string | null;
  departed_is_cross_group: boolean;
  operator_user_id: number | null;
  operator_name: string | null;
  share_card: AttendanceShareCard;
}

export interface TutorRosterPayload {
  attendance_date: string;
  current_operator: {
    id: number;
    display_name: string;
  };
  selected_care_group: TutorSelectedCareGroup | null;
  available_care_groups: TutorAvailableCareGroup[];
  summary: {
    total_in_care: number;
    pending_count: number;
    leave_count: number;
    arrived_count: number;
    departed_count: number;
  };
  expiring_soon_students: StudentItem[];
  expired_uninvited_students?: StudentItem[];
  items: TutorRosterItem[];
}

export interface TutorAttendanceActionResult {
  attendance_date: string;
  action: "arrived" | "departed";
  updated_count: number;
  updated_items: TutorRosterItem[];
  skipped_items: Array<{
    student_id: number;
    nickname: string;
    code: string;
    reason: string;
  }>;
}
