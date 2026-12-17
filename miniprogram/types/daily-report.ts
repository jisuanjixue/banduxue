import { ParentAttendancePayload } from "./attendance";
import { StudentHomeworkSummary } from "./homework";
import { AwardedHabitRuleSnapshot, HabitAwardResult, HabitPointRuleItem } from "./incentive";
import { MistakeExtractionItem, MistakeGuideCardItem, MistakeRecordItem } from "./mistake";

export type DailyReportStatus =
  | "collecting"
  | "ai_generating"
  | "ready_for_review"
  | "ai_fallback"
  | "sent";

export type GradeBand = "lower_primary" | "upper_primary";

export interface DailyReportPhotoItem {
  id: number;
  media_asset_id: number;
  is_handwriting_sample: boolean;
  contains_mistake: boolean;
  position: number;
  storage_public: boolean;
  signed_url: string | null;
  expires_in_seconds: number | null;
  expires_at: string | null;
  mistake_extraction?: MistakeExtractionItem | null;
}

export interface PinnedNextDayNote {
  daily_report_id: number;
  source_report_date: string;
  content: string;
  submitted_by_label: string;
  submitted_at: string | null;
  acknowledged: boolean;
  acknowledged_at: string | null;
  acknowledged_by_name: string | null;
}

export interface DailyReportRecord {
  id: number | null;
  student_id: number;
  report_date: string;
  grade_band: GradeBand;
  grade_band_label: string;
  status: DailyReportStatus;
  status_label: string;
  parent_visible: boolean;
  can_edit_next_day_note?: boolean;
  voice_media_asset_id?: number | null;
  voice_signed_url?: string | null;
  voice_transcript?: string | null;
  tutor_notes?: string;
  ai_highlight: string;
  ai_detail: string;
  ai_advice: string;
  ai_fallback_reason?: string | null;
  ai_fallback_message?: string | null;
  used_standard_template?: boolean;
  homework_summary_snapshot: Partial<StudentHomeworkSummary>;
  photos: DailyReportPhotoItem[];
  published_guide_card_count?: number;
  extracted_mistakes?: MistakeRecordItem[];
  selected_habit_rule_ids?: number[];
  awarded_habit_points?: number;
  awarded_habit_rules?: AwardedHabitRuleSnapshot[];
  max_photos?: number;
  sent_by_name: string | null;
  sent_at: string | null;
  parent_read?: boolean;
  first_read_at?: string | null;
  first_read_time_label?: string | null;
  first_read_by_label?: string | null;
  parent_reaction?: string | null;
  parent_reacted_at?: string | null;
  parent_reacted_by_label?: string | null;
  reaction_presets?: string[];
  next_day_note?: string;
  next_day_note_by_label?: string | null;
  next_day_note_submitted_at?: string | null;
  next_day_note_acknowledged?: boolean;
  next_day_note_acknowledged_at?: string | null;
  next_day_note_acknowledged_by_name?: string | null;
}

export interface DailyReportShareCard {
  title: string;
  summary: string;
  path: string;
}

export interface DailyReportStudentBrief {
  id: number;
  full_name: string;
  nickname: string;
  grade: number;
  campus_id: number;
  campus_name: string;
  campus_contact_phone: string;
  school_class_name: string;
  care_group_name: string;
  lifecycle_status: string;
  lifecycle_label: string;
  care_expires_on: string;
  habit_points_balance?: number;
  habit_points_total_earned?: number;
}

export interface ReadonlyExpiredNotice {
  title: string;
  message: string;
  campus_name: string;
  contact_phone: string;
  care_expires_on: string;
}

export interface DailyReportSummaryItem {
  id: number;
  report_date: string;
  grade_band: GradeBand;
  grade_band_label: string;
  ai_highlight: string;
  photo_count: number;
  sent_at: string | null;
  sent_by_name: string | null;
}

export interface BundledGuideCardEntry {
  mistake_id: number;
  subject: string;
  question_summary: string;
  knowledge_tags: string[];
  guide_card: MistakeGuideCardItem;
}

export interface StaffDailyReportGuideCardEditInput {
  mistake_record_id: number;
  step1_focus?: string;
  step2_hint?: string;
  step3_mini_check?: string;
  folded_answer?: string;
}

export interface StaffDailyReportPayload {
  report_date: string;
  student: DailyReportStudentBrief;
  attendance_summary: {
    status: string;
    status_label: string;
    arrived_time_label: string | null;
    departed_time_label: string | null;
  };
  homework_summary: StudentHomeworkSummary;
  available_habit_rules?: HabitPointRuleItem[];
  daily_report: DailyReportRecord;
  bundled_guide_cards?: BundledGuideCardEntry[];
  share_card: DailyReportShareCard | null;
  habit_award?: HabitAwardResult;
  published_guide_card_count?: number;
}

export interface ParentDailyReportsPayload {
  student: DailyReportStudentBrief;
  requested_date: string | null;
  readonly_expired_notice: ReadonlyExpiredNotice | null;
  report: DailyReportRecord | null;
  recent_reports: DailyReportSummaryItem[];
}

export interface ParentDailyOverviewPayload {
  requested_date: string;
  resolved_date: string;
  auto_resolved_historical: boolean;
  attendance_summary: ParentAttendancePayload;
  readonly_expired_notice: ReadonlyExpiredNotice | null;
  report: DailyReportRecord | null;
  recent_reports: DailyReportSummaryItem[];
}
