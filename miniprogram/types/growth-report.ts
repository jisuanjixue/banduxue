import { DailyReportStudentBrief, ReadonlyExpiredNotice } from "./daily-report";
import { IconName } from "./session";

export type GrowthReportPeriodType = "weekly" | "monthly";
export type GrowthReportStatus = "ai_generating" | "ready_for_review" | "ai_fallback" | "sent";

export interface GrowthReportDurationPoint {
  date: string;
  minutes: number;
}

export interface GrowthReportUnlockedBadge {
  student_badge_id: number;
  honor_badge_id: number | null;
  name: string;
  icon_key: IconName;
  unlocked_on: string;
}

export interface GrowthReportStatsSnapshot {
  attendance_days: number;
  avg_daily_duration_minutes: number;
  previous_avg_daily_duration_minutes: number | null;
  duration_delta_minutes: number | null;
  daily_duration_series: GrowthReportDurationPoint[];
  new_mistakes_count: number;
  mastered_mistakes_count: number;
  earned_habit_points: number;
  unlocked_badges: GrowthReportUnlockedBadge[];
}

export interface HandwritingSampleItem {
  photo_id: number | null;
  media_asset_id: number | null;
  daily_report_id?: number | null;
  report_date: string | null;
  storage_public: boolean;
  signed_url: string | null;
  expires_in_seconds: number | null;
  expires_at: string | null;
}

export interface GrowthReportItem {
  id: number;
  student_id: number;
  campus_id: number;
  period_type: GrowthReportPeriodType;
  period_label: string;
  period_start_on: string;
  period_end_on: string;
  status: GrowthReportStatus;
  status_label: string;
  parent_visible: boolean;
  title: string;
  stats_snapshot: GrowthReportStatsSnapshot;
  early_handwriting: HandwritingSampleItem | null;
  latest_handwriting: HandwritingSampleItem | null;
  ai_summary: string;
  ai_advice: string;
  ai_fallback_reason: string | null;
  ai_fallback_message: string | null;
  used_standard_template: boolean;
  sent_by_name: string | null;
  sent_at: string | null;
  created_at: string | null;
  updated_at: string | null;
}

export interface StaffGrowthReportsPayload {
  student: DailyReportStudentBrief;
  growth_reports: GrowthReportItem[];
  handwriting_samples: HandwritingSampleItem[];
}

export interface StaffGrowthReportDetailPayload {
  student: DailyReportStudentBrief;
  growth_report: GrowthReportItem;
  handwriting_samples: HandwritingSampleItem[];
}

export interface ParentGrowthReportsPayload {
  student: DailyReportStudentBrief;
  readonly_expired_notice: ReadonlyExpiredNotice | null;
  growth_reports: GrowthReportItem[];
}
