import {
  ProfileFeedbackType,
  StaffLearningMemoryAuditPayload,
  StaffTutoringProfilePayload
} from "../../types/tutoring-profile";
import { buildQueryString, requestJson } from "../http";

export const tutoringProfileApi = {
  fetchStaffTutoringProfile(studentId: number): Promise<StaffTutoringProfilePayload> {
    return requestJson<StaffTutoringProfilePayload>({
      method: "GET",
      path: `/staff/students/${studentId}/tutoring_profile`
    });
  },

  updateStaffManualNotes(
    studentId: number,
    payload: {
      manual_notes: string;
      expected_lock_version: number;
      change_reason?: string;
    }
  ): Promise<StaffTutoringProfilePayload> {
    return requestJson<StaffTutoringProfilePayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/staff/students/${studentId}/tutoring_profile/manual_notes`,
      data: payload as Record<string, unknown>
    });
  },

  submitStaffProfileFeedback(
    studentId: number,
    payload: {
      insight_key: string;
      correction_note: string;
      feedback_type?: ProfileFeedbackType;
      enqueue_refresh?: boolean;
    }
  ): Promise<StaffTutoringProfilePayload> {
    return requestJson<StaffTutoringProfilePayload>({
      method: "POST",
      path: `/staff/students/${studentId}/tutoring_profile/feedbacks`,
      data: payload as Record<string, unknown>
    });
  },

  refreshStaffTutoringProfile(
    studentId: number,
    params: { reference_date?: string } = {}
  ): Promise<StaffTutoringProfilePayload> {
    return requestJson<StaffTutoringProfilePayload>({
      method: "POST",
      path: `/staff/students/${studentId}/tutoring_profile/refresh`,
      data: params as Record<string, unknown>
    });
  },

  fetchStaffLearningMemoryAudit(
    studentId: number,
    filters: {
      snapshot_id?: number;
      insight_key?: string;
      evidence_type?: string;
      evidence_id?: number;
    } = {}
  ): Promise<StaffLearningMemoryAuditPayload> {
    const query = buildQueryString(filters as Record<string, unknown>);
    return requestJson<StaffLearningMemoryAuditPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/learning_memory_audit${query}`
    });
  }
};
