import { DailyReportStudentBrief, ReadonlyExpiredNotice } from "./daily-report";

export type MistakeSubject = "语文" | "数学" | "英语";

export type MistakeStatus = "pending_correction" | "corrected_on_site" | "mastered";

export type MistakeReviewState = "overdue" | "due_today" | "upcoming" | "mastered" | "unscheduled";

export type MistakeReviewOutcome = "passed" | "failed";

export type MistakeReviewSource = "practice_sheet" | "manual";

export type MistakeExtractionStatus =
  | "queued"
  | "processing"
  | "succeeded"
  | "failed"
  | "empty"
  | "resolved_manual";

export type MistakeGuideCardStatus =
  | "queued"
  | "generating"
  | "draft"
  | "ai_fallback"
  | "published";

export type MistakeGuideCardTriggerSource =
  | "top_weak_knowledge"
  | "practice_sheet"
  | "manual";

export interface MistakeGuideCardItem {
  id: number;
  campus_id?: number;
  student_id?: number;
  mistake_record_id: number;
  status: MistakeGuideCardStatus;
  status_label: string;
  prompt_version: string;
  content_hash?: string | null;
  cache_hit?: boolean;
  cache_eligible?: boolean;
  manually_edited?: boolean;
  fallback_reason?: string | null;
  fallback_reason_label?: string | null;
  trigger_source?: MistakeGuideCardTriggerSource;
  trigger_source_label?: string;
  step1_focus: string;
  step2_hint: string;
  step3_mini_check: string;
  folded_answer: string;
  answer_default_folded: boolean;
  generation_duration_ms?: number | null;
  can_edit?: boolean;
  can_retry?: boolean;
  updated_by_name?: string | null;
  approved_by_name?: string | null;
  approved_at?: string | null;
  published_via?: string | null;
  generated_at?: string | null;
  updated_at?: string | null;
}

export interface MistakePhotoAsset {
  media_asset_id: number;
  storage_public: boolean;
  signed_url: string;
  expires_in_seconds: number;
  expires_at: string;
}

export interface MistakeExtractionItem {
  id: number;
  student_id: number;
  daily_report_id: number | null;
  daily_report_photo_id: number | null;
  media_asset_id: number;
  recorded_date: string;
  status: MistakeExtractionStatus;
  status_label: string;
  extracted_count: number;
  error_code: string | null;
  error_message: string | null;
  can_retry: boolean;
  photo?: MistakePhotoAsset | null;
  created_at: string | null;
  completed_at: string | null;
}

export interface MistakeRecordItem {
  id: number;
  student_id: number;
  campus_id: number;
  daily_report_id: number | null;
  daily_report_photo_id: number | null;
  mistake_extraction_id: number | null;
  recorded_date: string;
  grade: number;
  subject: MistakeSubject;
  question_summary: string;
  knowledge_tags: string[];
  cause_diagnosis: string;
  status: MistakeStatus;
  status_label: string;
  next_status: MistakeStatus;
  next_status_label: string;
  status_updated_at: string | null;
  status_updated_time_label: string | null;
  status_updated_by_name: string | null;
  updated_by_name: string | null;
  source: "ai_vision" | "manual";
  source_label: string;
  source_media_asset_id: number | null;
  source_photo: MistakePhotoAsset | null;
  created_at: string | null;
  updated_at: string | null;
  // Staff spaced-review metadata (3 / 7 / 21-day Review Queue)
  review_stage?: number;
  review_stage_label?: string;
  next_pass_stage_label?: string;
  review_interval_days?: number | null;
  next_review_on?: string | null;
  last_reviewed_at?: string | null;
  review_retry_count?: number;
  mastery_evidence_count?: number;
  review_state?: MistakeReviewState;
  is_review_due?: boolean;
  is_review_overdue?: boolean;
  overdue_days?: number;
  // Parent gentle progress wording (never exposes overdue countdowns)
  review_progress_label?: string;
  // Spoiler-Free Socratic Guide Card (staff sees all states; parent ONLY sees published cards)
  guide_card?: MistakeGuideCardItem | null;
}

// Narrow 6-field input contract consumed by <tutor-guide-card-modal>.
// Both full MistakeRecordItem objects and bundled preview rows satisfy this structurally.
export interface GuideCardModalTarget {
  id: number;
  subject: MistakeSubject | string;
  recorded_date: string;
  question_summary: string;
  cause_diagnosis?: string;
  guide_card?: MistakeGuideCardItem | null;
}

export interface MistakeSummary {
  total_count: number;
  pending_count: number;
  corrected_count: number;
  mastered_count: number;
}

export interface StudentReviewQueueSummary {
  as_of_date: string;
  due_total_count: number;
  due_today_count: number;
  overdue_count: number;
  upcoming_count: number;
  max_overdue_days: number;
  preselected_review_mistake_ids: number[];
}

export interface ReviewQueueItem extends MistakeRecordItem {
  student_name?: string | null;
  student_nickname?: string | null;
  campus_name?: string | null;
  care_group_id?: number | null;
  care_group_name?: string | null;
}

export interface ReviewQueueStudentGroup {
  student: DailyReportStudentBrief;
  due_total_count: number;
  due_today_count: number;
  overdue_count: number;
  max_overdue_days: number;
  earliest_next_review_on: string;
  preselected_mistake_ids: number[];
  items: ReviewQueueItem[];
}

export interface StaffReviewQueueSummary {
  due_total_count: number;
  due_today_count: number;
  overdue_count: number;
  student_count: number;
  stage_counts: {
    stage_1_count: number;
    stage_2_count: number;
    stage_3_count: number;
  };
}

export interface StaffReviewQueuePayload {
  date: string;
  filters: {
    campus_id: number | null;
    care_group_id: number | null;
    student_id: number | null;
    subject: MistakeSubject | null;
    overdue_only: boolean;
  };
  summary: StaffReviewQueueSummary;
  students: ReviewQueueStudentGroup[];
  items: ReviewQueueItem[];
}

export interface StaffMistakesPayload {
  student: DailyReportStudentBrief;
  summary: MistakeSummary;
  review_queue?: StudentReviewQueueSummary;
  available_subjects: MistakeSubject[];
  available_tags: string[];
  active_extractions: MistakeExtractionItem[];
  mistakes: MistakeRecordItem[];
}

export interface ParentMistakesPayload {
  student: DailyReportStudentBrief;
  readonly_expired_notice: ReadonlyExpiredNotice | null;
  summary: MistakeSummary;
  available_subjects: MistakeSubject[];
  available_tags: string[];
  mistakes: MistakeRecordItem[];
}

export interface MistakeExtractionActionPayload {
  extraction: MistakeExtractionItem;
  created_mistakes: MistakeRecordItem[];
}

export interface MistakeReviewEventItem {
  id: number;
  campus_id: number;
  student_id: number;
  mistake_record_id: number;
  mistake_review_batch_id: number | null;
  practice_sheet_id: number | null;
  operator_user_id: number;
  operator_name: string;
  stage_before: number;
  stage_after: number;
  status_before: MistakeStatus;
  status_after: MistakeStatus;
  outcome: MistakeReviewOutcome;
  source: MistakeReviewSource;
  recorded_at: string | null;
}

export interface MistakeReviewBatchItem {
  id: number;
  campus_id: number;
  student_id: number;
  practice_sheet_id: number | null;
  operator_user_id: number;
  operator_name: string;
  idempotency_key: string;
  total_count: number;
  passed_count: number;
  failed_count: number;
  mastered_count: number;
  advanced_to_day_3_count?: number;
  advanced_to_day_7_count: number;
  advanced_to_day_21_count: number;
  skipped_mastered_count?: number;
  settled_at: string | null;
  settled_time_label: string | null;
}

export interface MistakeReviewSettlementSummary {
  total_count: number;
  passed_count: number;
  advanced_to_day_3_count?: number;
  advanced_to_day_7_count: number;
  advanced_to_day_21_count: number;
  mastered_count: number;
  failed_count: number;
  skipped_mastered_count?: number;
}

export interface StaffManualMistakeReviewPayload {
  mistake: MistakeRecordItem;
  event: MistakeReviewEventItem;
}

export interface StaffMistakeGuideCardPayload {
  mistake_id: number;
  mistake?: MistakeRecordItem;
  guide_card: MistakeGuideCardItem | null;
}
