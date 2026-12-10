import { DailyReportStudentBrief, ReadonlyExpiredNotice } from "./daily-report";

export type MistakeSubject = "语文" | "数学" | "英语";

export type MistakeStatus = "pending_correction" | "corrected_on_site" | "mastered";

export type MistakeExtractionStatus =
  | "queued"
  | "processing"
  | "succeeded"
  | "failed"
  | "empty"
  | "resolved_manual";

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
}

export interface MistakeSummary {
  total_count: number;
  pending_count: number;
  corrected_count: number;
  mastered_count: number;
}

export interface StaffMistakesPayload {
  student: DailyReportStudentBrief;
  summary: MistakeSummary;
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
