import {
  GuestDiagnosisSubmitPayload,
  GuestLandingPayload,
  ManagerGuestLeadsPayload,
  ReferralAttributionInput
} from "../../types/acquisition";
import { buildQueryString, requestJson, uploadFileJson } from "../http";

export const acquisitionApi = {
  fetchGuestLanding(params?: ReferralAttributionInput): Promise<GuestLandingPayload> {
    const query = buildQueryString((params || {}) as Record<string, unknown>);
    return requestJson<GuestLandingPayload>({
      method: "GET",
      path: `/guest/landing${query}`
    });
  },

  fetchGuestDiagnosis(diagnosisId: number): Promise<GuestDiagnosisSubmitPayload> {
    return requestJson<GuestDiagnosisSubmitPayload>({
      method: "GET",
      path: `/guest/diagnoses/${diagnosisId}`
    });
  },

  uploadGuestDiagnosisPhoto(options: {
    filePath: string;
    child_grade?: number;
    referral?: ReferralAttributionInput | null;
  }): Promise<GuestDiagnosisSubmitPayload> {
    const formData: Record<string, string> = {};
    if (options.child_grade && options.child_grade >= 1 && options.child_grade <= 6) {
      formData.child_grade = String(options.child_grade);
    }
    if (options.referral?.referral_code) {
      formData.referral_code = options.referral.referral_code;
    }
    if (options.referral?.scene) {
      formData.scene = options.referral.scene;
    }
    if (options.referral?.referrer_parent_id) {
      formData.referrer_parent_id = String(options.referral.referrer_parent_id);
    }
    if (options.referral?.referrer_student_id) {
      formData.referrer_student_id = String(options.referral.referrer_student_id);
    }

    return uploadFileJson<GuestDiagnosisSubmitPayload>({
      path: "/guest/diagnoses",
      filePath: options.filePath,
      name: "file",
      formData
    });
  },

  fetchManagerGuestLeads(params?: {
    referral_type?: "all" | "referred" | "organic";
    diagnosed_only?: boolean;
  }): Promise<ManagerGuestLeadsPayload> {
    const query = buildQueryString((params || {}) as Record<string, unknown>);
    return requestJson<ManagerGuestLeadsPayload>({
      method: "GET",
      path: `/manager/guest_leads${query}`
    });
  }
};
