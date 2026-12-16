import { DailyReportStudentBrief } from "./daily-report";
import {
  MistakeRecordItem,
  MistakeReviewBatchItem,
  MistakeReviewEventItem,
  MistakeReviewSettlementSummary,
  MistakeStatus,
  MistakeSubject,
  StudentReviewQueueSummary
} from "./mistake";

export type PracticeSheetStatus = "queued" | "generating" | "ready" | "failed";

export interface PracticeSheetQuestion {
  index: number;
  subject: MistakeSubject;
  knowledge_tag: string;
  prompt: string;
  answer: string;
  explanation: string;
  source_mistake_id: number;
}

export interface PracticeSheetPdfFile {
  media_asset_id: number;
  filename: string;
  byte_size: number;
  content_type: string;
  storage_public: boolean;
  signed_url: string;
  expires_in_seconds: number;
  expires_at: string;
}

export interface PracticeSheetSourceMistake {
  id: number;
  subject: MistakeSubject;
  status: MistakeStatus;
  status_label: string;
  knowledge_tags: string[];
  question_summary: string;
  review_stage?: number;
  review_stage_label?: string;
  next_pass_stage_label?: string;
  next_review_on?: string | null;
  review_retry_count?: number;
  mastery_evidence_count?: number;
  is_review_due?: boolean;
  is_review_overdue?: boolean;
}

export interface PracticeSheetItem {
  id: number;
  student_id: number;
  campus_id: number;
  title: string;
  practice_date: string;
  question_count: number;
  status: PracticeSheetStatus;
  status_label: string;
  error_code: string | null;
  error_message: string | null;
  can_retry: boolean;
  source_mistake_ids: number[];
  source_mistakes: PracticeSheetSourceMistake[];
  questions: PracticeSheetQuestion[];
  pdf_media_asset_id: number | null;
  pdf_file: PracticeSheetPdfFile | null;
  mastered_at: string | null;
  mastered_by_name: string | null;
  all_source_mistakes_mastered: boolean;
  latest_review_batch?: MistakeReviewBatchItem | null;
  created_by_name: string | null;
  created_at: string | null;
  completed_at: string | null;
}

export interface StaffPracticeSheetsPayload {
  student: DailyReportStudentBrief;
  review_queue?: StudentReviewQueueSummary;
  practice_sheets: PracticeSheetItem[];
}

export interface StaffPracticeSheetDetailPayload {
  student?: DailyReportStudentBrief;
  practice_sheet: PracticeSheetItem;
}

export interface PracticeSheetBatchMasterPayload {
  practice_sheet: PracticeSheetItem;
  mastered_count: number;
  updated_mistakes: MistakeRecordItem[];
}

export interface PracticeSheetSettleReviewsPayload {
  batch: MistakeReviewBatchItem;
  practice_sheet: PracticeSheetItem;
  summary: MistakeReviewSettlementSummary;
  events: MistakeReviewEventItem[];
  updated_mistakes: MistakeRecordItem[];
  idempotent_replay: boolean;
}
