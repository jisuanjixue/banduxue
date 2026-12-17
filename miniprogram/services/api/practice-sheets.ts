import { StaffDailyReportGuideCardEditInput } from "../../types/daily-report";
import {
  PracticeSheetBatchMasterPayload,
  PracticeSheetSettleReviewsPayload,
  StaffPracticeSheetDetailPayload,
  StaffPracticeSheetsPayload
} from "../../types/practice-sheet";
import { requestJson } from "../http";

export const practiceSheetsApi = {
  fetchStaffPracticeSheets(studentId: number): Promise<StaffPracticeSheetsPayload> {
    return requestJson<StaffPracticeSheetsPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/practice_sheets`
    });
  },

  fetchStaffPracticeSheet(
    studentId: number,
    sheetId: number
  ): Promise<StaffPracticeSheetDetailPayload> {
    return requestJson<StaffPracticeSheetDetailPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/practice_sheets/${sheetId}`
    });
  },

  createStaffPracticeSheet(
    studentId: number,
    payload: {
      mistake_ids?: number[];
      question_count?: number;
      practice_date?: string;
      use_review_queue_defaults?: boolean;
    }
  ): Promise<StaffPracticeSheetDetailPayload> {
    return requestJson<StaffPracticeSheetDetailPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/practice_sheets`,
      data: payload as Record<string, unknown>
    });
  },

  retryStaffPracticeSheet(
    studentId: number,
    sheetId: number
  ): Promise<StaffPracticeSheetDetailPayload> {
    return requestJson<StaffPracticeSheetDetailPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/practice_sheets/${sheetId}/retry`
    });
  },

  batchMasterPracticeSheet(
    studentId: number,
    sheetId: number
  ): Promise<PracticeSheetBatchMasterPayload> {
    return requestJson<PracticeSheetBatchMasterPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/practice_sheets/${sheetId}/batch_master`
    });
  },

  settlePracticeSheetReviews(
    studentId: number,
    sheetId: number,
    payload: {
      failed_mistake_ids: number[];
      idempotency_key: string;
      mistake_ids?: number[];
      review_date?: string;
    }
  ): Promise<PracticeSheetSettleReviewsPayload> {
    return requestJson<PracticeSheetSettleReviewsPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/practice_sheets/${sheetId}/settle_reviews`,
      data: payload as Record<string, unknown>
    });
  },

  confirmPublishPracticeSheet(
    studentId: number,
    sheetId: number,
    payload: {
      guide_card_mistake_ids?: number[];
      guide_card_edits?: StaffDailyReportGuideCardEditInput[];
    } = {}
  ): Promise<StaffPracticeSheetDetailPayload> {
    return requestJson<StaffPracticeSheetDetailPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/practice_sheets/${sheetId}/confirm_publish`,
      data: payload as Record<string, unknown>
    });
  }
};
