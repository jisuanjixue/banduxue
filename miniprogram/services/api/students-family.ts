import {
  AcceptInvitationPayload,
  FamilyMembersPayload,
  ParentInvitationIssued,
  ParentInvitationPreview,
  ParentStudentItem
} from "../../types/family";
import {
  ManagerStudentsPayload,
  StudentFilterParams,
  StudentItem,
  StudentUpsertPayload,
  TutorStudentsPayload
} from "../../types/student";
import { buildQueryString, requestJson } from "../http";

export const studentsFamilyApi = {
  fetchManagerStudents(filters: StudentFilterParams = {}): Promise<ManagerStudentsPayload> {
    const query = buildQueryString(filters as Record<string, unknown>);
    return requestJson<ManagerStudentsPayload>({
      method: "GET",
      path: `/manager/students${query}`
    });
  },

  createStudent(payload: StudentUpsertPayload): Promise<{ student: StudentItem }> {
    return requestJson<{ student: StudentItem }>({
      method: "POST",
      path: "/manager/students",
      data: payload as unknown as Record<string, unknown>
    });
  },

  updateStudent(
    id: number,
    payload: Partial<StudentUpsertPayload>
  ): Promise<{ student: StudentItem }> {
    return requestJson<{ student: StudentItem }>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/manager/students/${id}`,
      data: payload as unknown as Record<string, unknown>
    });
  },

  renewStudent(
    id: number,
    payload: { extend_days?: number; care_expires_on?: string } = { extend_days: 30 }
  ): Promise<{ student: StudentItem }> {
    return requestJson<{ student: StudentItem }>({
      method: "POST",
      path: `/manager/students/${id}/renew`,
      data: payload
    });
  },

  archiveStudent(id: number): Promise<{ student: StudentItem }> {
    return requestJson<{ student: StudentItem }>({
      method: "POST",
      path: `/manager/students/${id}/archive`
    });
  },

  transferStudent(
    id: number,
    payload: {
      target_campus_id: number;
      target_school_class_id: number;
      target_care_group_id: number;
      reason?: string;
    }
  ): Promise<{ student: StudentItem; transfer: Record<string, unknown> }> {
    return requestJson<{ student: StudentItem; transfer: Record<string, unknown> }>({
      method: "POST",
      path: `/manager/students/${id}/transfer`,
      data: payload as unknown as Record<string, unknown>
    });
  },

  fetchTutorStudents(filters: StudentFilterParams = {}): Promise<TutorStudentsPayload> {
    const query = buildQueryString(filters as Record<string, unknown>);
    return requestJson<TutorStudentsPayload>({
      method: "GET",
      path: `/tutor/students${query}`
    });
  },

  issuePrimaryParentInvitation(studentId: number): Promise<{ invitation: ParentInvitationIssued }> {
    return requestJson<{ invitation: ParentInvitationIssued }>({
      method: "POST",
      path: `/staff/students/${studentId}/parent_invitations`
    });
  },

  previewParentInvitation(token: string): Promise<{ invitation: ParentInvitationPreview }> {
    return requestJson<{ invitation: ParentInvitationPreview }>({
      method: "GET",
      path: `/parent_invitations/${encodeURIComponent(token)}`,
      requiresAuth: false
    });
  },

  acceptParentInvitation(token: string, relationLabel: string): Promise<AcceptInvitationPayload> {
    return requestJson<AcceptInvitationPayload>({
      method: "POST",
      path: `/parent_invitations/${encodeURIComponent(token)}/accept`,
      data: { relation_label: relationLabel }
    });
  },

  fetchParentStudents(): Promise<{ students: ParentStudentItem[] }> {
    return requestJson<{ students: ParentStudentItem[] }>({
      method: "GET",
      path: "/parent/students"
    });
  },

  fetchFamilyMembers(studentId: number): Promise<FamilyMembersPayload> {
    return requestJson<FamilyMembersPayload>({
      method: "GET",
      path: `/parent/students/${studentId}/family_members`
    });
  },

  issueFamilyInvitation(studentId: number): Promise<{ invitation: ParentInvitationIssued }> {
    return requestJson<{ invitation: ParentInvitationIssued }>({
      method: "POST",
      path: `/parent/students/${studentId}/family_invitations`
    });
  },

  removeFamilyMember(
    studentId: number,
    bindingId: number
  ): Promise<{ removed: boolean; bound_count: number; max_parents: number }> {
    return requestJson<{ removed: boolean; bound_count: number; max_parents: number }>({
      method: "DELETE",
      path: `/parent/students/${studentId}/family_members/${bindingId}`
    });
  }
};
