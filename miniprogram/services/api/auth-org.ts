import { ReferralAttributionInput } from "../../types/acquisition";
import {
  CampusItem,
  CampusStatus,
  CareGroupItem,
  SchoolClassItem,
  TutorAssignmentItem,
  TutorOrganizationPayload
} from "../../types/organization";
import { SessionPayload, UserRoleKey, WorkspacePayload } from "../../types/session";
import { requestJson } from "../http";

export const authOrgApi = {
  loginWithWechatPhone(
    loginCode: string,
    phoneCode: string,
    referral?: ReferralAttributionInput | null,
    options?: { skipGuestLead?: boolean }
  ): Promise<SessionPayload> {
    const data: Record<string, unknown> = {
      login_code: loginCode,
      phone_code: phoneCode
    };
    if (options?.skipGuestLead) data.skip_guest_lead = true;
    if (referral?.referral_code) data.referral_code = referral.referral_code;
    if (referral?.scene) data.scene = referral.scene;
    if (referral?.referrer_parent_id) data.referrer_parent_id = referral.referrer_parent_id;
    if (referral?.referrer_student_id) data.referrer_student_id = referral.referrer_student_id;

    return requestJson<SessionPayload>({
      method: "POST",
      path: "/auth/wechat_phone_login",
      data,
      requiresAuth: false
    });
  },

  loginWithPilotOpenid(
    loginCode: string,
    options?: {
      phoneNumber?: string;
      passcode?: string;
      invitationToken?: string;
      referral?: ReferralAttributionInput | null;
      skipGuestLead?: boolean;
    }
  ): Promise<SessionPayload> {
    const data: Record<string, unknown> = {
      login_code: loginCode
    };
    if (options?.phoneNumber) data.phone_number = options.phoneNumber;
    if (options?.passcode) data.passcode = options.passcode;
    if (options?.invitationToken) data.invitation_token = options.invitationToken;
    if (options?.skipGuestLead) data.skip_guest_lead = true;
    const referral = options?.referral;
    if (referral?.referral_code) data.referral_code = referral.referral_code;
    if (referral?.scene) data.scene = referral.scene;
    if (referral?.referrer_parent_id) data.referrer_parent_id = referral.referrer_parent_id;
    if (referral?.referrer_student_id) data.referrer_student_id = referral.referrer_student_id;

    return requestJson<SessionPayload>({
      method: "POST",
      path: "/auth/pilot_openid_login",
      data,
      requiresAuth: false
    });
  },

  fetchSession(): Promise<SessionPayload> {
    return requestJson<SessionPayload>({
      method: "GET",
      path: "/session"
    });
  },

  switchActiveRole(activeRole: UserRoleKey): Promise<SessionPayload> {
    return requestJson<SessionPayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: "/session/active_role",
      data: { active_role: activeRole }
    });
  },

  updateProfile(displayName: string): Promise<SessionPayload> {
    return requestJson<SessionPayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: "/session/profile",
      data: { display_name: displayName }
    });
  },

  logout(): Promise<{ status: string }> {
    return requestJson<{ status: string }>({
      method: "DELETE",
      path: "/session"
    });
  },

  fetchWorkspace(role: UserRoleKey): Promise<WorkspacePayload> {
    return requestJson<WorkspacePayload>({
      method: "GET",
      path: `/${role}/workspace`
    });
  },

  fetchCampuses(): Promise<{ campuses: CampusItem[] }> {
    return requestJson<{ campuses: CampusItem[] }>({
      method: "GET",
      path: "/manager/campuses"
    });
  },

  createCampus(payload: {
    name: string;
    address: string;
    contact_phone: string;
    status: CampusStatus;
  }): Promise<{ campus: CampusItem }> {
    return requestJson<{ campus: CampusItem }>({
      method: "POST",
      path: "/manager/campuses",
      data: payload
    });
  },

  updateCampus(
    id: number,
    payload: Partial<{
      name: string;
      address: string;
      contact_phone: string;
      status: CampusStatus;
    }>
  ): Promise<{ campus: CampusItem }> {
    return requestJson<{ campus: CampusItem }>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/manager/campuses/${id}`,
      data: payload
    });
  },

  fetchSchoolClasses(campusId: number): Promise<{ school_classes: SchoolClassItem[] }> {
    return requestJson<{ school_classes: SchoolClassItem[] }>({
      method: "GET",
      path: `/manager/campuses/${campusId}/school_classes`
    });
  },

  createSchoolClass(
    campusId: number,
    payload: { school_name: string; grade: number; class_number: number }
  ): Promise<{ school_class: SchoolClassItem }> {
    return requestJson<{ school_class: SchoolClassItem }>({
      method: "POST",
      path: `/manager/campuses/${campusId}/school_classes`,
      data: payload
    });
  },

  updateSchoolClass(
    id: number,
    payload: Partial<{ school_name: string; grade: number; class_number: number }>
  ): Promise<{ school_class: SchoolClassItem }> {
    return requestJson<{ school_class: SchoolClassItem }>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/manager/school_classes/${id}`,
      data: payload
    });
  },

  fetchCareGroups(campusId: number): Promise<{ care_groups: CareGroupItem[] }> {
    return requestJson<{ care_groups: CareGroupItem[] }>({
      method: "GET",
      path: `/manager/campuses/${campusId}/care_groups`
    });
  },

  createCareGroup(
    campusId: number,
    payload: {
      name: string;
      grade_band_description: string;
      lead_tutor_user_id: number | null;
    }
  ): Promise<{ care_group: CareGroupItem }> {
    return requestJson<{ care_group: CareGroupItem }>({
      method: "POST",
      path: `/manager/campuses/${campusId}/care_groups`,
      data: payload
    });
  },

  updateCareGroup(
    id: number,
    payload: Partial<{
      name: string;
      grade_band_description: string;
      lead_tutor_user_id: number | null;
    }>
  ): Promise<{ care_group: CareGroupItem }> {
    return requestJson<{ care_group: CareGroupItem }>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/manager/care_groups/${id}`,
      data: payload
    });
  },

  fetchTutorAssignments(campusId?: number): Promise<{ tutor_assignments: TutorAssignmentItem[] }> {
    const query = campusId ? `?campus_id=${campusId}` : "";
    return requestJson<{ tutor_assignments: TutorAssignmentItem[] }>({
      method: "GET",
      path: `/manager/tutor_assignments${query}`
    });
  },

  createTutorAssignment(payload: {
    tutor_name: string;
    phone_number: string;
    campus_id: number;
    care_group_id: number | null;
    active?: boolean;
  }): Promise<{ tutor_assignment: TutorAssignmentItem }> {
    return requestJson<{ tutor_assignment: TutorAssignmentItem }>({
      method: "POST",
      path: "/manager/tutor_assignments",
      data: payload
    });
  },

  updateTutorAssignment(
    id: number,
    payload: Partial<{
      tutor_name: string;
      phone_number: string;
      campus_id: number;
      care_group_id: number | null;
      active: boolean;
    }>
  ): Promise<{ tutor_assignment: TutorAssignmentItem }> {
    return requestJson<{ tutor_assignment: TutorAssignmentItem }>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/manager/tutor_assignments/${id}`,
      data: payload
    });
  },

  fetchTutorOrganization(): Promise<TutorOrganizationPayload> {
    return requestJson<TutorOrganizationPayload>({
      method: "GET",
      path: "/tutor/organization"
    });
  }
};
