// Production WeChat Mini Program adapter wiring PracticeSheetFlow into
// components/tutor-practice-sheet-modal without leaking ApiClient or wx.* into the module.

import {
  createPracticeSheetFlow,
  PracticeSheetBackendPort,
  PracticeSheetFlow,
  PracticeSheetSettledEvent,
  PracticeSheetViewState
} from "../modules/practice-sheet-flow";
import { ApiClient } from "../services/api";
import { wechatDevice } from "./wechat-device";

export interface WechatPracticeSheetHost {
  setData(patch: Partial<PracticeSheetViewState>): void;
  triggerEvent(name: string, detail?: unknown): void;
}

const wechatPracticeSheetBackend: PracticeSheetBackendPort = {
  fetchPracticeSheet: (studentId, sheetId) =>
    ApiClient.fetchStaffPracticeSheet(studentId, sheetId),
  createPracticeSheet: (studentId, payload) =>
    ApiClient.createStaffPracticeSheet(studentId, payload),
  retryPracticeSheet: (studentId, sheetId) =>
    ApiClient.retryStaffPracticeSheet(studentId, sheetId),
  settlePracticeSheetReviews: (studentId, sheetId, payload) =>
    ApiClient.settlePracticeSheetReviews(studentId, sheetId, payload),
  confirmPublishPracticeSheet: (studentId, sheetId) =>
    ApiClient.confirmPublishPracticeSheet(studentId, sheetId)
};

// Mounts PracticeSheetFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatPracticeSheetFlow(host: WechatPracticeSheetHost): PracticeSheetFlow {
  const flow = createPracticeSheetFlow(
    { backend: wechatPracticeSheetBackend, device: wechatDevice },
    {
      render(patch) {
        if (Object.keys(patch).length > 0) {
          host.setData(patch);
        }
      },
      notifyUpdated() {
        host.triggerEvent("updated");
      },
      notifySettled(detail: PracticeSheetSettledEvent) {
        host.triggerEvent("settled", detail);
      },
      requestClose() {
        host.triggerEvent("close");
      }
    }
  );
  host.setData(flow.getState());
  return flow;
}
