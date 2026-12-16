import { DailyReportStudentBrief } from "./daily-report";

export type ProfileFeedbackType = "inaccurate" | "outdated" | "supplement" | "resolved";

export type ObservationFeedbackStatus = "none" | "corrected_pending_refresh" | "incorporated";

export interface KnowledgeSnapshotItem {
  id: number;
  campus_id: number;
  student_id: number;
  subject: string;
  knowledge_code: string;
  knowledge_label: string;
  total_mistakes_count: number;
  review_pass_count: number;
  review_fail_count: number;
  mastery_score: number;
  mastery_tier_label?: string;
  evidence_mistake_ids: number[];
  evidence_event_ids: number[];
  last_evaluated_at: string | null;
}

export interface ProfileRevisionItem {
  id: number;
  lock_version_before: number;
  lock_version_after: number;
  previous_notes: string;
  new_notes: string;
  change_reason: string | null;
  editor_user_id: number;
  editor_name: string;
  recorded_at: string | null;
}

export interface ProfileFeedbackItem {
  id: number;
  insight_key: string;
  insight_snapshot: string;
  feedback_type: ProfileFeedbackType;
  feedback_type_label: string;
  correction_note: string;
  ai_version_at_feedback: number;
  submitted_by_user_id: number;
  submitted_by_name: string;
  recorded_at: string | null;
}

export interface AiObservationItem {
  key: string;
  category: string;
  title: string;
  detail: string;
  evidence_snapshot_ids: number[];
  evidence_event_ids: number[];
  evidence_mistake_ids: number[];
  evidence_feedback_ids: number[];
  evidence_snapshot_count: number;
  evidence_event_count: number;
  corrected: boolean;
  feedback_status: ObservationFeedbackStatus;
  latest_feedback: ProfileFeedbackItem | null;
}

export interface TutoringProfileManualZone {
  title: string;
  priority_notice: string;
  manual_notes: string;
  lock_version: number;
  updated_by_user_id: number | null;
  updated_by_name: string | null;
  updated_at: string | null;
  max_length: number;
  revisions_count: number;
  revisions: ProfileRevisionItem[];
}

export interface TutoringProfileAiZone {
  title: string;
  readonly_notice: string;
  ai_version: number;
  refreshed_at: string | null;
  headline: string;
  learning_rhythm: string;
  care_tips: string;
  window: {
    l2_days: number;
    l1_days: number;
    as_of?: string;
  };
  incorporated_feedback_ids: number[];
  observations: AiObservationItem[];
  evidence_refs: Array<Record<string, unknown>>;
  feedbacks: ProfileFeedbackItem[];
}

export interface FeedbackTypeOption {
  code: ProfileFeedbackType;
  label: string;
}

export interface StaffTutoringProfilePayload {
  student: DailyReportStudentBrief;
  readonly_frozen: boolean;
  frozen_at: string | null;
  manual_zone: TutoringProfileManualZone;
  ai_zone: TutoringProfileAiZone;
  l2_snapshots: KnowledgeSnapshotItem[];
  available_feedback_types: FeedbackTypeOption[];
  revision?: ProfileRevisionItem;
  feedback?: ProfileFeedbackItem;
}

export interface AuditMistakeFact {
  id: number;
  recorded_date: string;
  subject: string;
  knowledge_tags: string[];
  question_summary: string;
  cause_diagnosis: string;
  status: string;
  status_label: string;
  review_stage: number;
  review_stage_label: string;
  review_retry_count: number;
  mastery_evidence_count: number;
}

export interface AuditReviewEventFact {
  id: number;
  mistake_record_id: number;
  operator_name: string;
  stage_before: number;
  stage_after: number;
  status_before: string;
  status_after: string;
  outcome: "passed" | "failed";
  source: "practice_sheet" | "manual";
  recorded_at: string | null;
}

export interface AuditedObservationTrace extends AiObservationItem {
  l2_snapshots: KnowledgeSnapshotItem[];
  l1_mistakes: AuditMistakeFact[];
  l1_review_events: AuditReviewEventFact[];
  l1_feedbacks: ProfileFeedbackItem[];
}

export interface AuditedKnowledgeSnapshot extends KnowledgeSnapshotItem {
  l1_mistakes: AuditMistakeFact[];
  l1_review_events: AuditReviewEventFact[];
}

export interface AuditDailyReportFact {
  id: number;
  report_date: string;
  status: string;
  status_label: string;
  ai_highlight: string;
  tutor_notes: string;
  sent_at: string | null;
}

export interface AuditAttendanceRecordFact {
  id: number;
  attendance_date: string;
  status: string;
  arrived_at: string | null;
  departed_at: string | null;
}

export interface AuditHomeworkTaskFact {
  id: number;
  homework_date: string;
  subject: string;
  title: string;
  task_kind: string;
  status: string;
  status_label: string;
  duration_minutes: number;
  exempt: boolean;
}

export interface StaffLearningMemoryAuditPayload {
  student: DailyReportStudentBrief;
  readonly_frozen: boolean;
  filters?: {
    snapshot_id: number | null;
    insight_key: string | null;
    evidence_type: string | null;
    evidence_id: number | null;
  };
  l3_profile: {
    id: number | null;
    ai_version: number;
    ai_refreshed_at: string | null;
    manual_lock_version: number;
    manual_updated_at: string | null;
    manual_updated_by_name: string | null;
    ai_summary: Record<string, unknown>;
    ai_evidence_refs: Array<Record<string, unknown>>;
    observations_trace: AuditedObservationTrace[];
  };
  l2_snapshots: AuditedKnowledgeSnapshot[];
  l1_facts: {
    mistake_records: AuditMistakeFact[];
    review_events: AuditReviewEventFact[];
    profile_feedbacks: ProfileFeedbackItem[];
    manual_note_revisions: ProfileRevisionItem[];
    daily_reports?: AuditDailyReportFact[];
    attendance_records?: AuditAttendanceRecordFact[];
    student_homework_tasks?: AuditHomeworkTaskFact[];
  };
  evidence_counts: {
    l2_snapshots: number;
    l1_mistakes: number;
    l1_review_events: number;
    l1_feedbacks: number;
    l1_daily_reports?: number;
    l1_attendance_records?: number;
    l1_homework_tasks?: number;
    manual_revisions: number;
  };
}
