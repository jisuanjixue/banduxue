import { AttendanceStatusKey } from "./attendance";
import { DailyReportStatus } from "./daily-report";

export interface SupervisionCampusOption {
  id: number;
  name: string;
}

export interface SupervisionTutorBrief {
  id: number | null;
  display_name: string;
  is_lead: boolean;
}

export interface SupervisionSummary {
  total_in_care: number;
  pending_count: number;
  leave_count: number;
  arrived_count: number;
  in_campus_count: number;
  departed_count: number;
  expected_report_count: number;
  sent_report_count: number;
  unsent_report_count: number;
  parent_read_count: number;
  unread_report_count: number;
  attendance_rate_percent: number;
  report_send_rate_percent: number;
  parent_read_rate_percent: number;
}

export interface SupervisionCareGroupProgress {
  care_group_id: number;
  care_group_name: string;
  grade_band_description: string;
  campus_id: number;
  campus_name: string;
  responsible_tutors: SupervisionTutorBrief[];
  responsible_tutor_names_label: string;
  total_in_care: number;
  arrived_count: number;
  leave_count: number;
  departed_count: number;
  expected_report_count: number;
  sent_report_count: number;
  unsent_report_count: number;
  parent_read_count: number;
  unread_report_count: number;
  report_send_rate_percent: number;
  parent_read_rate_percent: number;
  is_lagging: boolean;
}

export interface SupervisionUnsentStudentItem {
  student_id: number;
  full_name: string;
  nickname: string;
  grade: number;
  campus_id: number;
  campus_name: string;
  care_group_id: number;
  care_group_name: string;
  school_class_name: string;
  attendance_status: AttendanceStatusKey;
  attendance_status_label: string;
  arrived_at_label: string | null;
  departed_at_label: string | null;
  daily_report_id: number | null;
  daily_report_status: DailyReportStatus | null;
  daily_report_status_label: string;
  ai_fallback: boolean;
  operator_name: string | null;
  responsible_tutors: SupervisionTutorBrief[];
  responsible_tutor_names_label: string;
  can_proxy_send: boolean;
}

export interface SupervisionUnreadReportItem {
  daily_report_id: number;
  student_id: number;
  full_name: string;
  nickname: string;
  grade: number;
  campus_id: number;
  campus_name: string;
  care_group_id: number;
  care_group_name: string;
  school_class_name: string;
  sent_at: string | null;
  sent_at_label: string | null;
  sent_by_name: string;
  bound_parent_count: number;
  has_bound_parents: boolean;
  responsible_tutors: SupervisionTutorBrief[];
  responsible_tutor_names_label: string;
}

export interface ManagerSupervisionDashboardPayload {
  report_date: string;
  is_today: boolean;
  selected_campus_id: number | null;
  selected_campus_name: string;
  selected_care_group_id: number | null;
  selected_care_group_name: string | null;
  campuses: SupervisionCampusOption[];
  summary: SupervisionSummary;
  care_groups: SupervisionCareGroupProgress[];
  unsent_arrived_students: SupervisionUnsentStudentItem[];
  unread_sent_reports: SupervisionUnreadReportItem[];
}
