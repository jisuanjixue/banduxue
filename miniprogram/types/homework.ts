import { PinnedNextDayNote } from "./daily-report";

export type HomeworkSource = "manual" | "ai_ocr";

export interface HomeworkItemRecord {
  id: number;
  subject: string;
  title: string;
  estimated_minutes: number;
  position: number;
  source: HomeworkSource;
}

export interface HomeworkDraftItem {
  localId: string;
  subject: string;
  title: string;
  estimated_minutes: number;
  source: HomeworkSource;
}

export interface HomeworkSchoolClassSummary {
  id: number;
  campus_id: number;
  campus_name: string;
  school_name: string;
  grade: number;
  class_number: number;
  full_name: string;
  synced_in_care_students_count: number;
  homework_items_count: number;
}

export interface SyncedStudentBrief {
  id: number;
  full_name: string;
  nickname: string;
  care_group_id: number;
  care_group_name: string;
}

export interface SchoolHomeworkListRecord {
  id: number | null;
  school_class_id: number;
  homework_date: string;
  source_media_asset_id: number | null;
  updated_by_name: string | null;
  updated_at: string | null;
  items: HomeworkItemRecord[];
}

export interface TutorSchoolHomeworkPayload {
  homework_date: string;
  school_classes: HomeworkSchoolClassSummary[];
  selected_school_class: HomeworkSchoolClassSummary | null;
  synced_in_care_students_count: number;
  synced_students: SyncedStudentBrief[];
  homework_list: SchoolHomeworkListRecord | null;
  subject_presets: string[];
}

export interface AddHomeworkItemPayload extends TutorSchoolHomeworkPayload {
  item: HomeworkItemRecord;
}

export interface ParseHomeworkPhotoPayload {
  ai_status: "parsed" | "ai_fallback";
  fallback_reason: "timeout" | "error" | "empty" | null;
  fallback_to_manual: boolean;
  message: string;
  source_media_asset_id: number | null;
  school_class_id: number;
  homework_date: string;
  draft_items: Array<{
    subject: string;
    title: string;
    estimated_minutes: number;
    source: HomeworkSource;
  }>;
}

export type StudentHomeworkStatus = "not_started" | "in_progress" | "completed" | "corrected";
export type StudentHomeworkTaskKind = "shared" | "custom";

export interface StudentHomeworkTaskItem {
  id: number;
  task_key: string;
  task_id: number | null;
  homework_item_id: number | null;
  task_kind: StudentHomeworkTaskKind;
  subject: string;
  title: string;
  estimated_minutes: number;
  position: number;
  source: string;
  status: StudentHomeworkStatus;
  status_label: string;
  next_status: StudentHomeworkStatus;
  next_status_action_label: string;
  exempt: boolean;
  duration_minutes: number;
  timer_running: boolean;
  timer_started_at: string | null;
  elapsed_seconds: number;
}

export interface StudentHomeworkSummary {
  total_count: number;
  completed_count: number;
  corrected_count: number;
  in_progress_count: number;
  not_started_count: number;
  exempt_count: number;
  custom_count: number;
  total_duration_minutes: number;
  completion_rate_percent: number;
  active_timer_task_key: string | null;
}

export interface StudentHomeworkBoardPayload {
  homework_date: string;
  student: {
    id: number;
    full_name: string;
    nickname: string;
    grade: number;
    lifecycle_status: string;
    school_class_id: number;
    school_class_name: string;
    care_group_id: number;
    care_group_name: string;
  };
  synced_active: boolean;
  school_homework_list_id: number | null;
  pinned_next_day_note?: PinnedNextDayNote | null;
  quick_duration_presets: number[];
  subject_presets: string[];
  status_options: Array<{ key: StudentHomeworkStatus; label: string }>;
  summary: StudentHomeworkSummary;
  items: StudentHomeworkTaskItem[];
}

export interface StudentHomeworkActionPayload extends StudentHomeworkBoardPayload {
  task: StudentHomeworkTaskItem;
}

export interface StudentHomeworkStopTimerPayload extends StudentHomeworkActionPayload {
  elapsed_seconds: number;
  added_minutes: number;
}
