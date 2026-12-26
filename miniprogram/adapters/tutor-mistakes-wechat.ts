// Production WeChat Mini Program adapter wiring TutorMistakesFlow into
// components/tutor-mistakes-panel without leaking ApiClient or wx.* into the module.

import {
  createTutorMistakesFlow,
  TutorMistakesBackendPort,
  TutorMistakesFlow,
  TutorMistakesViewState
} from "../modules/tutor-mistakes-flow";
import { ApiClient } from "../services/api";
import { wechatDevice } from "./wechat-device";

export interface WechatTutorMistakesHost {
  setData(patch: Partial<TutorMistakesViewState>): void;
}

const wechatTutorMistakesBackend: TutorMistakesBackendPort = {
  fetchTutorStudents: (filters) => ApiClient.fetchTutorStudents(filters),
  fetchStudentMistakes: (studentId, filters) =>
    ApiClient.fetchStaffStudentMistakes(studentId, filters),
  fetchPracticeSheets: (studentId) => ApiClient.fetchStaffPracticeSheets(studentId),
  uploadExtractionPhoto: (studentId, params) =>
    ApiClient.uploadMistakeExtractionPhoto(studentId, params),
  retryExtraction: (studentId, extractionId) =>
    ApiClient.retryMistakeExtraction(studentId, extractionId),
  updateMistakeStatus: (studentId, mistakeId, status) =>
    ApiClient.updateStaffMistakeStatus(studentId, mistakeId, status),
  recordManualReview: (studentId, mistakeId, payload) =>
    ApiClient.recordStaffMistakeReview(studentId, mistakeId, payload)
};

// Mounts TutorMistakesFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatTutorMistakesFlow(host: WechatTutorMistakesHost): TutorMistakesFlow {
  const flow = createTutorMistakesFlow(
    { backend: wechatTutorMistakesBackend, device: wechatDevice },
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
