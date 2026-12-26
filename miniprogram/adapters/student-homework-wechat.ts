// Production WeChat Mini Program adapter wiring StudentHomeworkFlow into
// components/tutor-student-homework-card without leaking ApiClient or wx.* into the module.

import {
  createStudentHomeworkFlow,
  StudentHomeworkBackendPort,
  StudentHomeworkFlow,
  StudentHomeworkViewState
} from "../modules/student-homework-flow";
import { ApiClient } from "../services/api";
import { showConfirm } from "../utils/feedback";
import { wechatDevice } from "./wechat-device";

export interface WechatStudentHomeworkHost {
  setData(patch: Partial<StudentHomeworkViewState>): void;
}

const wechatStudentHomeworkBackend: StudentHomeworkBackendPort = {
  fetchTutorStudents: (filters) => ApiClient.fetchTutorStudents(filters),
  fetchStudentHomework: (studentId, date) => ApiClient.fetchStudentHomework(studentId, date),
  updateProgress: (studentId, payload) =>
    ApiClient.updateStudentHomeworkProgress(studentId, payload),
  startTimer: (studentId, payload) => ApiClient.startStudentHomeworkTimer(studentId, payload),
  stopTimer: (studentId, payload) => ApiClient.stopStudentHomeworkTimer(studentId, payload),
  createCustomTask: (studentId, payload) => ApiClient.createStudentCustomTask(studentId, payload),
  deleteCustomTask: (studentId, taskId) => ApiClient.deleteStudentCustomTask(studentId, taskId),
  acknowledgeNextDayNote: (reportId) => ApiClient.acknowledgeNextDayNote(reportId)
};

// Mounts StudentHomeworkFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatStudentHomeworkFlow(
  host: WechatStudentHomeworkHost
): StudentHomeworkFlow {
  const flow = createStudentHomeworkFlow(
    {
      backend: wechatStudentHomeworkBackend,
      device: wechatDevice,
      feedback: { showConfirm }
    },
    {
      render(patch) {
        if (Object.keys(patch).length > 0) {
          host.setData(patch);
        }
      }
    }
  );
  host.setData(flow.getState());
  return flow;
}
