import { SessionPayload } from "./session";
import { StudentItem } from "./student";

export type ParentInvitationType = "primary_parent" | "family_member";

export interface ParentStudentItem extends StudentItem {
  campus_contact_phone: string;
  is_primary_parent: boolean;
  relation_label: string;
  max_parents: number;
}

export interface FamilyMemberItem {
  id: number;
  user_id: number;
  relation_label: string;
  display_name: string;
  masked_phone: string;
  is_primary: boolean;
  is_self: boolean;
  bound_at: string;
}

export interface FamilyMembersPayload {
  student_id: number;
  student_nickname: string;
  bound_count: number;
  max_parents: number;
  is_primary_parent: boolean;
  members: FamilyMemberItem[];
}

export interface ParentInvitationIssued {
  id: number;
  token: string;
  invitation_type: ParentInvitationType;
  student_id: number;
  student_nickname: string;
  student_grade: number;
  campus_name: string;
  expires_at: string;
  max_uses: number;
  remaining_quota: number;
  share_path: string;
  share_title: string;
}

export interface ParentInvitationPreview {
  valid: boolean;
  reason: string | null;
  token?: string;
  invitation_type?: ParentInvitationType;
  invitation_type_label?: string;
  student_nickname?: string;
  student_grade?: number;
  campus_name?: string;
  bound_count?: number;
  max_parents?: number;
  remaining_quota?: number;
  expires_at?: string;
}

export interface AcceptInvitationPayload {
  already_bound: boolean;
  binding: FamilyMemberItem;
  student: ParentStudentItem;
  session: SessionPayload;
}
