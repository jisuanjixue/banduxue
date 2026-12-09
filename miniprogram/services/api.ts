import { ENV_CONFIG } from "../config/env";
import {
  ParentAttendancePayload,
  ParentLeaveActionPayload,
  TutorAttendanceActionResult,
  TutorRosterPayload
} from "../types/attendance";
import {
  DailyReportRecord,
  ParentDailyReportsPayload,
  PinnedNextDayNote,
  StaffDailyReportPayload
} from "../types/daily-report";
import { ManagerSupervisionDashboardPayload } from "../types/supervision";
import {
  AcceptInvitationPayload,
  FamilyMembersPayload,
  ParentInvitationIssued,
  ParentInvitationPreview,
  ParentStudentItem
} from "../types/family";
import {
  AddHomeworkItemPayload,
  HomeworkSource,
  ParseHomeworkPhotoPayload,
  StudentHomeworkActionPayload,
  StudentHomeworkBoardPayload,
  StudentHomeworkStatus,
  StudentHomeworkStopTimerPayload,
  TutorSchoolHomeworkPayload
} from "../types/homework";
import {
  CampusItem,
  CampusStatus,
  CareGroupItem,
  SchoolClassItem,
  TutorAssignmentItem,
  TutorOrganizationPayload
} from "../types/organization";
import { ApiErrorPayload, SessionPayload, UserRoleKey, WorkspacePayload } from "../types/session";
import {
  ManagerStudentsPayload,
  StudentFilterParams,
  StudentItem,
  StudentUpsertPayload,
  TutorStudentsPayload
} from "../types/student";

interface ApiAuthHandlers {
  getToken: () => string;
  onUnauthorized: () => void;
}

let authHandlers: ApiAuthHandlers = {
  getToken: () => "",
  onUnauthorized: () => {}
};

// Allows SessionService to wire token injection & 401 cleanup without circular imports.
export function bindApiAuthHandlers(handlers: ApiAuthHandlers): void {
  authHandlers = handlers;
}

export class ApiRequestError extends Error {
  readonly statusCode: number;
  readonly code: string;

  constructor(statusCode: number, code: string, message: string) {
    super(message);
    this.statusCode = statusCode;
    this.code = code;
  }
}

interface RequestOptions {
  method: "GET" | "POST" | "PUT" | "DELETE";
  path: string;
  data?: Record<string, unknown>;
  requiresAuth?: boolean;
  overrideMethod?: "PATCH";
}

function requestJson<T>(options: RequestOptions): Promise<T> {
  const { method, path, data, requiresAuth = true, overrideMethod } = options;
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
    Accept: "application/json"
  };

  if (overrideMethod) {
    // WeChat wx.request does not universally support PATCH across older base libs,
    // so Rails Rack::MethodOverride via X-Http-Method-Override guarantees compatibility.
    headers["X-Http-Method-Override"] = overrideMethod;
  }

  if (requiresAuth) {
    const token = authHandlers.getToken();
    if (token) {
      headers.Authorization = `Bearer ${token}`;
    }
  }

  return new Promise<T>((resolve, reject) => {
    wx.request({
      url: `${ENV_CONFIG.apiBaseUrl}${path}`,
      method,
      header: headers,
      data: data || {},
      success: (res) => {
        if (res.statusCode >= 200 && res.statusCode < 300) {
          resolve(res.data as T);
          return;
        }

        const errBody = (res.data || {}) as Partial<ApiErrorPayload>;
        if (res.statusCode === 401 && requiresAuth) {
          authHandlers.onUnauthorized();
        }
        reject(
          new ApiRequestError(
            res.statusCode,
            errBody.code || "request_failed",
            errBody.message || "服务暂不可用，请稍后重试"
          )
        );
      },
      fail: (err) => {
        reject(
          new ApiRequestError(0, "network_error", err.errMsg || "网络连接失败，请检查服务端是否已启动")
        );
      }
    });
  });
}

interface UploadOptions {
  path: string;
  filePath: string;
  name?: string;
  formData?: Record<string, string>;
  timeoutMs?: number;
}

function uploadFileJson<T>(options: UploadOptions): Promise<T> {
  const { path, filePath, name = "file", formData = {}, timeoutMs = 25000 } = options;
  const headers: Record<string, string> = {
    Accept: "application/json"
  };
  const token = authHandlers.getToken();
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }

  return new Promise<T>((resolve, reject) => {
    wx.uploadFile({
      url: `${ENV_CONFIG.apiBaseUrl}${path}`,
      filePath,
      name,
      header: headers,
      formData,
      timeout: timeoutMs,
      success: (res) => {
        let parsed: unknown = {};
        try {
          parsed = res.data ? JSON.parse(res.data) : {};
        } catch (_err) {
          parsed = {};
        }

        if (res.statusCode >= 200 && res.statusCode < 300) {
          resolve(parsed as T);
          return;
        }

        const errBody = (parsed || {}) as Partial<ApiErrorPayload>;
        if (res.statusCode === 401) {
          authHandlers.onUnauthorized();
        }
        reject(
          new ApiRequestError(
            res.statusCode,
            errBody.code || "upload_failed",
            errBody.message || "图片上传或识别失败，请稍后重试"
          )
        );
      },
      fail: (err) => {
        reject(
          new ApiRequestError(0, "network_error", err.errMsg || "图片上传网络异常，请改用手动快捷录入")
        );
      }
    });
  });
}

export const ApiClient = {
  loginWithWechatPhone(loginCode: string, phoneCode: string): Promise<SessionPayload> {
    return requestJson<SessionPayload>({
      method: "POST",
      path: "/auth/wechat_phone_login",
      data: { login_code: loginCode, phone_code: phoneCode },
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
  },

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
  },

  fetchParentAttendance(studentId: number, date?: string): Promise<ParentAttendancePayload> {
    const query = buildQueryString({ date });
    return requestJson<ParentAttendancePayload>({
      method: "GET",
      path: `/parent/students/${studentId}/attendance${query}`
    });
  },

  submitLeaveRequest(
    studentId: number,
    payload: { reason: string; attendance_date?: string }
  ): Promise<ParentLeaveActionPayload> {
    return requestJson<ParentLeaveActionPayload>({
      method: "POST",
      path: `/parent/students/${studentId}/leave_requests`,
      data: payload
    });
  },

  cancelLeaveRequest(
    studentId: number,
    leaveRequestId: number
  ): Promise<ParentLeaveActionPayload> {
    return requestJson<ParentLeaveActionPayload>({
      method: "DELETE",
      path: `/parent/students/${studentId}/leave_requests/${leaveRequestId}`
    });
  },

  fetchTutorAttendances(params: {
    care_group_id?: number;
    date?: string;
  } = {}): Promise<TutorRosterPayload> {
    const query = buildQueryString(params as Record<string, unknown>);
    return requestJson<TutorRosterPayload>({
      method: "GET",
      path: `/tutor/attendances${query}`
    });
  },

  checkInStudents(payload: {
    student_id?: number;
    student_ids?: number[];
    attendance_date?: string;
  }): Promise<TutorAttendanceActionResult> {
    return requestJson<TutorAttendanceActionResult>({
      method: "POST",
      path: "/tutor/attendances/check_in",
      data: payload as Record<string, unknown>
    });
  },

  checkOutStudents(payload: {
    student_id?: number;
    student_ids?: number[];
    attendance_date?: string;
  }): Promise<TutorAttendanceActionResult> {
    return requestJson<TutorAttendanceActionResult>({
      method: "POST",
      path: "/tutor/attendances/check_out",
      data: payload as Record<string, unknown>
    });
  },

  fetchTutorSchoolHomeworkLists(params: {
    school_class_id?: number;
    date?: string;
  } = {}): Promise<TutorSchoolHomeworkPayload> {
    const query = buildQueryString(params as Record<string, unknown>);
    return requestJson<TutorSchoolHomeworkPayload>({
      method: "GET",
      path: `/tutor/school_homework_lists${query}`
    });
  },

  addSchoolHomeworkItem(payload: {
    school_class_id: number;
    homework_date?: string;
    subject: string;
    title: string;
    estimated_minutes: number;
  }): Promise<AddHomeworkItemPayload> {
    return requestJson<AddHomeworkItemPayload>({
      method: "POST",
      path: "/tutor/school_homework_lists/items",
      data: payload as Record<string, unknown>
    });
  },

  saveSchoolHomeworkList(payload: {
    school_class_id: number;
    homework_date?: string;
    source_media_asset_id?: number | null;
    mode?: "replace" | "append";
    items: Array<{
      subject: string;
      title: string;
      estimated_minutes: number;
      source?: HomeworkSource;
    }>;
  }): Promise<TutorSchoolHomeworkPayload> {
    return requestJson<TutorSchoolHomeworkPayload>({
      method: "PUT",
      path: "/tutor/school_homework_lists",
      data: payload as Record<string, unknown>
    });
  },

  deleteSchoolHomeworkItem(itemId: number): Promise<TutorSchoolHomeworkPayload> {
    return requestJson<TutorSchoolHomeworkPayload>({
      method: "DELETE",
      path: `/tutor/school_homework_lists/items/${itemId}`
    });
  },

  parseHomeworkNoticePhoto(params: {
    school_class_id: number;
    homework_date: string;
    filePath: string;
  }): Promise<ParseHomeworkPhotoPayload> {
    return uploadFileJson<ParseHomeworkPhotoPayload>({
      path: "/tutor/school_homework_lists/parse_photo",
      filePath: params.filePath,
      name: "file",
      formData: {
        school_class_id: String(params.school_class_id),
        homework_date: params.homework_date
      },
      timeoutMs: 25000
    });
  },

  fetchStudentHomework(studentId: number, date?: string): Promise<StudentHomeworkBoardPayload> {
    const query = buildQueryString({ date });
    return requestJson<StudentHomeworkBoardPayload>({
      method: "GET",
      path: `/tutor/students/${studentId}/homework${query}`
    });
  },

  createStudentCustomTask(
    studentId: number,
    payload: {
      homework_date?: string;
      subject: string;
      title: string;
      estimated_minutes: number;
    }
  ): Promise<StudentHomeworkActionPayload> {
    return requestJson<StudentHomeworkActionPayload>({
      method: "POST",
      path: `/tutor/students/${studentId}/homework/custom_tasks`,
      data: payload as Record<string, unknown>
    });
  },

  deleteStudentCustomTask(studentId: number, taskId: number): Promise<StudentHomeworkBoardPayload> {
    return requestJson<StudentHomeworkBoardPayload>({
      method: "DELETE",
      path: `/tutor/students/${studentId}/homework/custom_tasks/${taskId}`
    });
  },

  updateStudentHomeworkProgress(
    studentId: number,
    payload: {
      homework_date?: string;
      task_id?: number | null;
      homework_item_id?: number | null;
      status?: StudentHomeworkStatus;
      duration_minutes?: number;
      exempt?: boolean;
    }
  ): Promise<StudentHomeworkActionPayload> {
    return requestJson<StudentHomeworkActionPayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/tutor/students/${studentId}/homework/progress`,
      data: payload as Record<string, unknown>
    });
  },

  startStudentHomeworkTimer(
    studentId: number,
    payload: {
      homework_date?: string;
      task_id?: number | null;
      homework_item_id?: number | null;
    }
  ): Promise<StudentHomeworkActionPayload> {
    return requestJson<StudentHomeworkActionPayload>({
      method: "POST",
      path: `/tutor/students/${studentId}/homework/timer/start`,
      data: payload as Record<string, unknown>
    });
  },

  stopStudentHomeworkTimer(
    studentId: number,
    payload: {
      homework_date?: string;
      task_id?: number | null;
      homework_item_id?: number | null;
      mark_completed?: boolean;
    }
  ): Promise<StudentHomeworkStopTimerPayload> {
    return requestJson<StudentHomeworkStopTimerPayload>({
      method: "POST",
      path: `/tutor/students/${studentId}/homework/timer/stop`,
      data: payload as Record<string, unknown>
    });
  },

  fetchStaffDailyReport(studentId: number, date?: string): Promise<StaffDailyReportPayload> {
    const query = buildQueryString({ date });
    return requestJson<StaffDailyReportPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/daily_report${query}`
    });
  },

  uploadDailyReportPhoto(
    studentId: number,
    params: {
      report_date: string;
      filePath: string;
      is_handwriting_sample?: boolean;
      contains_mistake?: boolean;
    }
  ): Promise<StaffDailyReportPayload> {
    return uploadFileJson<StaffDailyReportPayload>({
      path: `/staff/students/${studentId}/daily_report/photos`,
      filePath: params.filePath,
      name: "file",
      formData: {
        report_date: params.report_date,
        is_handwriting_sample: String(Boolean(params.is_handwriting_sample)),
        contains_mistake: String(Boolean(params.contains_mistake))
      }
    });
  },

  updateDailyReportPhoto(
    studentId: number,
    photoId: number,
    payload: { is_handwriting_sample?: boolean; contains_mistake?: boolean }
  ): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/staff/students/${studentId}/daily_report/photos/${photoId}`,
      data: payload as Record<string, unknown>
    });
  },

  deleteDailyReportPhoto(studentId: number, photoId: number): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "DELETE",
      path: `/staff/students/${studentId}/daily_report/photos/${photoId}`
    });
  },

  uploadDailyReportVoice(
    studentId: number,
    params: { report_date: string; filePath: string }
  ): Promise<StaffDailyReportPayload> {
    return uploadFileJson<StaffDailyReportPayload>({
      path: `/staff/students/${studentId}/daily_report/voice`,
      filePath: params.filePath,
      name: "file",
      formData: { report_date: params.report_date }
    });
  },

  generateDailyReportDraft(
    studentId: number,
    payload: { report_date?: string; tutor_notes?: string }
  ): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/daily_report/generate`,
      data: payload as Record<string, unknown>
    });
  },

  applyDailyReportTemplate(
    studentId: number,
    reportDate?: string
  ): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/daily_report/apply_template`,
      data: { report_date: reportDate }
    });
  },

  confirmSendDailyReport(
    studentId: number,
    payload: {
      report_date?: string;
      ai_highlight?: string;
      ai_detail?: string;
      ai_advice?: string;
    }
  ): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/daily_report/confirm_send`,
      data: payload as Record<string, unknown>
    });
  },

  fetchParentDailyReports(studentId: number, date?: string): Promise<ParentDailyReportsPayload> {
    const query = buildQueryString({ date });
    return requestJson<ParentDailyReportsPayload>({
      method: "GET",
      path: `/parent/students/${studentId}/daily_reports${query}`
    });
  },

  reactToDailyReport(
    studentId: number,
    reportId: number,
    reaction: string
  ): Promise<{ report: DailyReportRecord }> {
    return requestJson<{ report: DailyReportRecord }>({
      method: "POST",
      path: `/parent/students/${studentId}/daily_reports/${reportId}/reaction`,
      data: { reaction }
    });
  },

  saveDailyReportNextDayNote(
    studentId: number,
    reportId: number,
    nextDayNote: string
  ): Promise<{ report: DailyReportRecord }> {
    return requestJson<{ report: DailyReportRecord }>({
      method: "PUT",
      path: `/parent/students/${studentId}/daily_reports/${reportId}/next_day_note`,
      data: { next_day_note: nextDayNote }
    });
  },

  acknowledgeNextDayNote(reportId: number): Promise<{ pinned_next_day_note: PinnedNextDayNote }> {
    return requestJson<{ pinned_next_day_note: PinnedNextDayNote }>({
      method: "POST",
      path: `/staff/daily_reports/${reportId}/acknowledge_next_day_note`
    });
  },

  fetchManagerSupervisionDashboard(params: {
    campus_id?: number | null;
    care_group_id?: number | null;
    date?: string;
  } = {}): Promise<ManagerSupervisionDashboardPayload> {
    const query = buildQueryString(params as Record<string, unknown>);
    return requestJson<ManagerSupervisionDashboardPayload>({
      method: "GET",
      path: `/manager/supervision_dashboard${query}`
    });
  }
};

function buildQueryString(params: Record<string, unknown>): string {
  const parts: string[] = [];
  Object.keys(params).forEach((key) => {
    const val = params[key];
    if (val !== undefined && val !== null && val !== "") {
      parts.push(`${encodeURIComponent(key)}=${encodeURIComponent(String(val))}`);
    }
  });
  return parts.length > 0 ? `?${parts.join("&")}` : "";
}
