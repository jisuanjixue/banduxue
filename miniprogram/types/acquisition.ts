import { MistakePhotoAsset } from "./mistake";

export interface ReferralAttributionInput {
  referral_code?: string;
  scene?: string;
  referrer_parent_id?: number;
  referrer_student_id?: number;
}

export interface GuestReferrerBanner {
  referral_code: string | null;
  student_nickname: string;
  relation_label: string;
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

export interface OpenCampusOption {
  id: number;
  name: string;
  address: string;
  contact_phone: string;
}

export type TrialPassStatus = "issued" | "redeemed" | "converted";

export interface GuestTrialPassItem {
  id: number;
  code: string;
  status: TrialPassStatus;
  status_label: string;
  child_nickname: string;
  school_name: string;
  grade: number;
  grade_label: string;
  campus_id: number;
  campus_name: string | null;
  campus_address: string | null;
  campus_contact_phone: string | null;
  planned_visit_date: string;
  masked_phone: string;
  referrer: GuestReferrerBanner | null;
  redeemed_at: string | null;
  converted_at: string | null;
  created_at: string | null;
  created_time_label: string;
}

export interface ClaimTrialPassInput {
  child_nickname: string;
  school_name: string;
  grade: number;
  campus_id: number;
  planned_visit_date: string;
  referral_code?: string;
  scene?: string;
  referrer_parent_id?: number;
  referrer_student_id?: number;
}

export interface GuestTrialPassClaimPayload {
  lead: GuestLeadSelf;
  trial_pass: GuestTrialPassItem;
}

export interface GuestTrialPassesPayload {
  lead: GuestLeadSelf;
  campuses: OpenCampusOption[];
  default_campus_id: number | null;
  trial_passes: GuestTrialPassItem[];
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
  campuses: OpenCampusOption[];
  default_campus_id: number | null;
  trial_passes: GuestTrialPassItem[];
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

export interface ManagerTrialPassItem {
  id: number;
  code: string;
  status: TrialPassStatus;
  status_label: string;
  phone_number: string;
  masked_phone: string;
  child_nickname: string;
  school_name: string;
  grade: number;
  grade_label: string;
  campus_id: number;
  campus_name: string | null;
  planned_visit_date: string;
  referral_source_label: string;
  referrer: ManagerLeadReferrer | null;
  redeemed_at: string | null;
  redeemed_time_label: string;
  redeemed_by_name: string | null;
  converted_at: string | null;
  converted_time_label: string;
  converted_by_name: string | null;
  reward_extend_days: number;
  reward_habit_points: number;
  reward_note: string | null;
  reward_student_expires_on_after: string | null;
  created_at: string | null;
  created_time_label: string;
}

export interface ManagerTrialPassesSummary {
  total_count: number;
  issued_count: number;
  redeemed_count: number;
  converted_count: number;
  referred_converted_count: number;
}

export interface ManagerTrialPassesPayload {
  summary: ManagerTrialPassesSummary;
  trial_passes: ManagerTrialPassItem[];
}

export interface ManagerTrialPassActionPayload {
  trial_pass: ManagerTrialPassItem;
}

export interface ConvertTrialPassInput {
  reward_extend_days: number;
  reward_habit_points: number;
  reward_note?: string;
}

export interface ParentReferralShareCard {
  referral_code: string;
  referrer_display_name: string;
  share_title: string;
  share_subtitle: string;
  share_path: string;
  button_text: string;
  dev_preview_path: string;
}

export interface ParentReferralItem {
  id: number;
  code: string;
  status: TrialPassStatus;
  status_label: string;
  progress_step: number;
  child_nickname: string;
  school_name: string;
  grade: number;
  grade_label: string;
  campus_name: string | null;
  masked_phone: string;
  planned_visit_date: string;
  redeemed_time_label: string;
  converted_time_label: string;
  reward_extend_days: number;
  reward_habit_points: number;
  reward_note: string | null;
  reward_student_expires_on_after: string | null;
  created_time_label: string;
}

export interface ParentReferralsSummary {
  total_count: number;
  issued_count: number;
  redeemed_count: number;
  converted_count: number;
  total_reward_days: number;
  total_reward_points: number;
}

export interface ParentReferralsPayload {
  can_share: boolean;
  share_card: ParentReferralShareCard | null;
  summary: ParentReferralsSummary;
  referrals: ParentReferralItem[];
}

export type ProgressPosterTheme = "growth_report" | "daily_report" | "badge";

export interface ProgressPosterMetric {
  label: string;
  value: string;
  unit: string;
}

export interface ProgressPosterBadge {
  student_badge_id: number;
  name: string;
  icon_key: string;
  unlocked_on: string | null;
}

export interface ProgressPosterHandwritingSlot {
  media_asset_id: number;
  storage_public: boolean;
  signed_url: string;
  expires_in_seconds: number;
  expires_at: string;
  report_date: string | null;
}

export interface ProgressPosterQrcode {
  scene: string;
  page: string;
  referral_code: string;
  content_type: string;
  data_uri: string;
  media_asset: MistakePhotoAsset | null;
  caption_title: string;
  caption_subtitle: string;
}

export interface ProgressPosterPayload {
  privacy_protected: boolean;
  privacy_badge_text: string;
  theme: ProgressPosterTheme;
  theme_label: string;
  student_nickname: string;
  grade: number;
  grade_label: string;
  referrer_display_name: string;
  headline: string;
  highlight_tagline: string;
  metrics: ProgressPosterMetric[];
  unlocked_badges: ProgressPosterBadge[];
  handwriting_comparison: {
    available: boolean;
    early: ProgressPosterHandwritingSlot | null;
    latest: ProgressPosterHandwritingSlot | null;
  };
  teacher_excerpt: string;
  qrcode: ProgressPosterQrcode;
  share_card: ParentReferralShareCard;
}

export interface OpenPosterEventDetail {
  theme?: ProgressPosterTheme;
  dailyReportId?: number;
  growthReportId?: number;
  studentBadgeId?: number;
}
