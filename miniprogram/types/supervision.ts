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

export interface SupervisionStudentBase {
  student_id: number;
  full_name: string;
  nickname: string;
  grade: number;
  campus_id: number;
  campus_name: string;
  care_group_id: number;
  care_group_name: string;
  school_class_name: string;
  responsible_tutors: SupervisionTutorBrief[];
  responsible_tutor_names_label: string;
}

export interface SupervisionUnsentStudentItem extends SupervisionStudentBase {
  attendance_status: AttendanceStatusKey;
  attendance_status_label: string;
  arrived_at_label: string | null;
  departed_at_label: string | null;
  daily_report_id: number | null;
  daily_report_status: DailyReportStatus | null;
  daily_report_status_label: string;
  ai_fallback: boolean;
  operator_name: string | null;
  can_proxy_send: boolean;
}

export interface SupervisionUnreadReportItem extends SupervisionStudentBase {
  daily_report_id: number;
  sent_at: string | null;
  sent_at_label: string | null;
  sent_by_name: string;
  bound_parent_count: number;
  has_bound_parents: boolean;
}

export interface LearningLoopMetrics {
  period_days: number;
  period_start_date: string;
  period_end_date: string;
  completed_review_events_count: number;
  overdue_backlog_count: number;
  due_today_count: number;
  review_on_time_rate_percent: number;
  stage_3_review_attempts_count: number;
  graduated_21d_count: number;
  mastery_graduation_rate_percent: number;
  guide_card_total_count: number;
  guide_card_fallback_count: number;
  guide_card_fallback_rate_percent: number;
  guide_card_timeout_fallback_count: number;
  guide_card_timeout_fallback_rate_percent: number;
  guide_card_cache_hit_count: number;
  guide_card_cache_hit_rate_percent: number;
}

export interface CampusLearningLoopComparison {
  campus_id: number;
  campus_name: string;
  completed_review_events_count: number;
  overdue_backlog_count: number;
  due_today_count: number;
  review_on_time_rate_percent: number;
  stage_3_review_attempts_count: number;
  graduated_21d_count: number;
  mastery_graduation_rate_percent: number;
  guide_card_total_count: number;
  guide_card_fallback_count: number;
  guide_card_fallback_rate_percent: number;
  guide_card_timeout_fallback_count: number;
  guide_card_timeout_fallback_rate_percent: number;
  guide_card_cache_hit_count: number;
  guide_card_cache_hit_rate_percent: number;
}

export interface ManagerSupervisionDashboardPayload {
  report_date: string;
  period_days?: number;
  is_today: boolean;
  scope_mode?: "brand_owner" | "campus_manager";
  can_view_all_campuses?: boolean;
  selected_campus_id: number | null;
  selected_campus_name: string;
  selected_care_group_id: number | null;
  selected_care_group_name: string | null;
  campuses: SupervisionCampusOption[];
  summary: SupervisionSummary;
  learning_loop_metrics?: LearningLoopMetrics;
  campus_comparisons?: CampusLearningLoopComparison[];
  care_groups: SupervisionCareGroupProgress[];
  unsent_arrived_students: SupervisionUnsentStudentItem[];
  unread_sent_reports: SupervisionUnreadReportItem[];
}
