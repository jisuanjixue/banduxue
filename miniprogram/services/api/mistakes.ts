import {
  MistakeExtractionActionPayload,
  MistakeRecordItem,
  MistakeReviewOutcome,
  MistakeStatus,
  MistakeSubject,
  ParentMistakesPayload,
  StaffManualMistakeReviewPayload,
  StaffMistakeGuideCardPayload,
  StaffMistakesPayload,
  StaffReviewQueuePayload
} from "../../types/mistake";
import { buildQueryString, requestJson, uploadFileJson } from "../http";

export const mistakesApi = {
  fetchStaffReviewQueue(
    filters: {
      campus_id?: number;
      care_group_id?: number;
      student_id?: number;
      subject?: MistakeSubject | string;
      date?: string;
      overdue_only?: boolean;
    } = {}
  ): Promise<StaffReviewQueuePayload> {
    const query = buildQueryString(filters as Record<string, unknown>);
    return requestJson<StaffReviewQueuePayload>({
      method: "GET",
      path: `/staff/review_queue${query}`
    });
  },

  fetchStaffStudentMistakes(
    studentId: number,
    filters: { subject?: string; status?: string; knowledge_tag?: string; date?: string } = {}
  ): Promise<StaffMistakesPayload> {
    const query = buildQueryString(filters as Record<string, unknown>);
    return requestJson<StaffMistakesPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/mistakes${query}`
    });
  },

  uploadMistakeExtractionPhoto(
    studentId: number,
    params: { filePath: string; recorded_date?: string }
  ): Promise<MistakeExtractionActionPayload> {
    const formData: Record<string, string> = {};
    if (params.recorded_date) {
      formData.recorded_date = params.recorded_date;
    }
    return uploadFileJson<MistakeExtractionActionPayload>({
      path: `/staff/students/${studentId}/mistake_extractions`,
      filePath: params.filePath,
      name: "file",
      formData
    });
  },

  retryMistakeExtraction(
    studentId: number,
    extractionId: number
  ): Promise<MistakeExtractionActionPayload> {
    return requestJson<MistakeExtractionActionPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/mistake_extractions/${extractionId}/retry`
    });
  },

  createManualMistake(
    studentId: number,
    payload: {
      subject: MistakeSubject;
      question_summary: string;
      knowledge_tags: string[];
      cause_diagnosis: string;
      recorded_date?: string;
      mistake_extraction_id?: number;
      source_media_asset_id?: number;
    }
  ): Promise<{ mistake: MistakeRecordItem }> {
    return requestJson<{ mistake: MistakeRecordItem }>({
      method: "POST",
      path: `/staff/students/${studentId}/mistakes`,
      data: payload as Record<string, unknown>
    });
  },

  updateStaffMistake(
    studentId: number,
    mistakeId: number,
    payload: {
      subject?: MistakeSubject;
      question_summary?: string;
      knowledge_tags?: string[];
      cause_diagnosis?: string;
      status?: MistakeStatus;
    }
  ): Promise<{ mistake: MistakeRecordItem }> {
    return requestJson<{ mistake: MistakeRecordItem }>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/staff/students/${studentId}/mistakes/${mistakeId}`,
      data: payload as Record<string, unknown>
    });
  },

  updateStaffMistakeStatus(
    studentId: number,
    mistakeId: number,
    status: MistakeStatus
  ): Promise<{ mistake: MistakeRecordItem }> {
    return requestJson<{ mistake: MistakeRecordItem }>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/staff/students/${studentId}/mistakes/${mistakeId}/status`,
      data: { status }
    });
  },

  recordStaffMistakeReview(
    studentId: number,
    mistakeId: number,
    payload: {
      outcome: MistakeReviewOutcome;
      review_date?: string;
    }
  ): Promise<StaffManualMistakeReviewPayload> {
    return requestJson<StaffManualMistakeReviewPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/mistakes/${mistakeId}/review`,
      data: payload as Record<string, unknown>
    });
  },

  fetchStaffMistakeGuideCard(
    studentId: number,
    mistakeId: number
  ): Promise<StaffMistakeGuideCardPayload> {
    return requestJson<StaffMistakeGuideCardPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/mistakes/${mistakeId}/guide_card`
    });
  },

  generateStaffMistakeGuideCard(
    studentId: number,
    mistakeId: number
  ): Promise<StaffMistakeGuideCardPayload> {
    return requestJson<StaffMistakeGuideCardPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/mistakes/${mistakeId}/guide_card`
    });
  },

  updateStaffMistakeGuideCard(
    studentId: number,
    mistakeId: number,
    payload: {
      step1_focus?: string;
      step2_hint?: string;
      step3_mini_check?: string;
      folded_answer?: string;
    }
  ): Promise<StaffMistakeGuideCardPayload> {
    return requestJson<StaffMistakeGuideCardPayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/staff/students/${studentId}/mistakes/${mistakeId}/guide_card`,
      data: payload as Record<string, unknown>
    });
  },

  retryStaffMistakeGuideCard(
    studentId: number,
    mistakeId: number
  ): Promise<StaffMistakeGuideCardPayload> {
    return requestJson<StaffMistakeGuideCardPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/mistakes/${mistakeId}/guide_card/retry`
    });
  },

  fetchParentStudentMistakes(
    studentId: number,
    filters: { subject?: string; status?: string; knowledge_tag?: string } = {}
  ): Promise<ParentMistakesPayload> {
    const query = buildQueryString(filters as Record<string, unknown>);
    return requestJson<ParentMistakesPayload>({
      method: "GET",
      path: `/parent/students/${studentId}/mistakes${query}`
    });
  },

  fetchParentStudentMistakeDetail(
    studentId: number,
    mistakeId: number
  ): Promise<{ mistake: MistakeRecordItem }> {
    return requestJson<{ mistake: MistakeRecordItem }>({
      method: "GET",
      path: `/parent/students/${studentId}/mistakes/${mistakeId}`
    });
  }
};
