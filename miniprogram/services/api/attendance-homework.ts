import {
  ParentAttendancePayload,
  ParentLeaveActionPayload,
  TutorAttendanceActionResult,
  TutorRosterPayload
} from "../../types/attendance";
import {
  AddHomeworkItemPayload,
  HomeworkSource,
  ParseHomeworkPhotoPayload,
  StudentHomeworkActionPayload,
  StudentHomeworkBoardPayload,
  StudentHomeworkStatus,
  StudentHomeworkStopTimerPayload,
  TutorSchoolHomeworkPayload
} from "../../types/homework";
import { buildQueryString, requestJson, uploadFileJson } from "../http";

export const attendanceHomeworkApi = {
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
  }
};
