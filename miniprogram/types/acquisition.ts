import { MistakePhotoAsset } from "./mistake";

export interface ReferralAttributionInput {
  referral_code?: string;
  scene?: string;
  referrer_parent_id?: number;
  referrer_student_id?: number;
}

export interface GuestReferrerBanner {
  referral_code: string | null;
  parent_user_id: number;
  student_id: number | null;
  student_nickname: string;
  relation_label: string;
  campus_id: number | null;
  campus_name: string | null;
  referrer_display_name: string;
  endorsement_label: string;
}

export type GuestDiagnosisStatus = "queued" | "processing" | "succeeded" | "failed";

export interface GuestDiagnosisItem {
  id: number;
  status: GuestDiagnosisStatus;
  status_label: string;
  child_grade: number | null;
  subject: string | null;
  weak_knowledge_points: string[];
  mistake_summary: string | null;
  cause_analysis: string | null;
  home_guidance: string | null;
  error_code: string | null;
  error_message: string | null;
  source_photo: MistakePhotoAsset | null;
  created_at: string | null;
  completed_at: string | null;
  time_label: string;
}

export interface GuestLeadSelf {
  id: number;
  phone_number: string;
  masked_phone: string;
  diagnosis_used_count: number;
  diagnosis_quota_limit: number;
  remaining_quota: number;
  quota_exhausted: boolean;
  referrer: GuestReferrerBanner | null;
}

export interface GuestLandingPayload {
  authenticated: boolean;
  phone_masked: string | null;
  quota_limit: number;
  used_count: number;
  remaining_quota: number;
  quota_exhausted: boolean;
  referrer: GuestReferrerBanner | null;
  lead: GuestLeadSelf | null;
  diagnoses: GuestDiagnosisItem[];
}

export interface GuestDiagnosisSubmitPayload {
  lead: GuestLeadSelf;
  diagnosis: GuestDiagnosisItem;
}

export interface ManagerLeadReferrer {
  parent_user_id: number;
  parent_name: string;
  relation_label: string;
  student_id: number | null;
  student_nickname: string | null;
  campus_id: number | null;
  campus_name: string | null;
  display_label: string;
}

export interface ManagerGuestLeadItem {
  id: number;
  phone_number: string;
  masked_phone: string;
  authorized_at: string | null;
  authorized_time_label: string;
  diagnosis_used_count: number;
  diagnosis_quota_limit: number;
  remaining_quota: number;
  quota_exhausted: boolean;
  latest_grade: number | null;
  latest_subject: string | null;
  latest_weak_points_summary: string | null;
  last_diagnosed_at: string | null;
  last_diagnosed_time_label: string;
  referral_source_label: string;
  referrer: ManagerLeadReferrer | null;
  recent_diagnoses: GuestDiagnosisItem[];
}

export interface ManagerGuestLeadsSummary {
  total_leads_count: number;
  diagnosed_leads_count: number;
  referred_leads_count: number;
  quota_exhausted_count: number;
}

export interface ManagerGuestLeadsPayload {
  summary: ManagerGuestLeadsSummary;
  guest_leads: ManagerGuestLeadItem[];
}
