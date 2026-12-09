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
