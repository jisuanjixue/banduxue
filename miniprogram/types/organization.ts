import { UserRoleKey } from "./session";

export type CampusStatus = "open" | "closed";

export interface CampusItem {
  id: number;
  name: string;
  address: string;
  contact_phone: string;
  status: CampusStatus;
  status_label: string;
  school_class_count: number;
  care_group_count: number;
}

export interface SchoolClassItem {
  id: number;
  campus_id: number;
  school_name: string;
  grade: number;
  class_number: number;
  full_name: string;
}

export interface CareGroupItem {
  id: number;
  campus_id: number;
  name: string;
  grade_band_description: string;
  lead_tutor_user_id: number | null;
  lead_tutor_name: string | null;
  lead_tutor_phone: string | null;
}

export interface TutorAssignmentItem {
  id: number;
  user_id: number;
  tutor_name: string;
  phone_number: string;
  masked_phone: string;
  campus_id: number;
  campus_name: string;
  care_group_id: number | null;
  care_group_name: string | null;
  active: boolean;
  status_label: string;
  user_roles: UserRoleKey[];
}

export interface TutorOrganizationCampus {
  id: number;
  name: string;
  address: string;
  contact_phone: string;
  status: CampusStatus;
  care_groups: Array<{
    id: number;
    name: string;
    grade_band_description: string;
    lead_tutor_user_id: number | null;
    lead_tutor_name: string | null;
    is_primary: boolean;
  }>;
  school_classes: Array<{
    id: number;
    school_name: string;
    grade: number;
    class_number: number;
    full_name: string;
  }>;
}

export interface TutorOrganizationPayload {
  primary_care_group_id: number | null;
  assigned_care_group_ids: number[];
  campuses: TutorOrganizationCampus[];
}
