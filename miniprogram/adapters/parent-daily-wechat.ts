// Production WeChat Mini Program adapter wiring ParentDailyFlow into
// components/parent-daily-panel without leaking ApiClient or wx.* into the module.

import {
  createParentDailyFlow,
  ParentDailyBackendPort,
  ParentDailyFlow,
  ParentDailyViewState
} from "../modules/parent-daily-flow";
import { ApiClient } from "../services/api";
import { wechatDevice } from "./wechat-device";

export interface WechatParentDailyHost {
  setData(patch: Partial<ParentDailyViewState>): void;
  triggerEvent(name: string, detail?: unknown): void;
}

const wechatParentDailyBackend: ParentDailyBackendPort = {
  fetchParentDailyOverview: (studentId, date) => ApiClient.fetchParentDailyOverview(studentId, date),
  reactToDailyReport: (studentId, reportId, reaction) =>
    ApiClient.reactToDailyReport(studentId, reportId, reaction),
  saveDailyReportNextDayNote: (studentId, reportId, nextDayNote) =>
    ApiClient.saveDailyReportNextDayNote(studentId, reportId, nextDayNote),
  submitLeaveRequest: (studentId, payload) => ApiClient.submitLeaveRequest(studentId, payload),
  cancelLeaveRequest: (studentId, leaveId) => ApiClient.cancelLeaveRequest(studentId, leaveId)
};

// Mounts ParentDailyFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatParentDailyFlow(host: WechatParentDailyHost): ParentDailyFlow {
  const flow = createParentDailyFlow(
    {
      backend: wechatParentDailyBackend,
      previewImages(urls, current) {
        void wechatDevice.previewImages(urls, current);
      }
    },
    {
      render(patch) {
        if (Object.keys(patch).length > 0) {
          host.setData(patch);
        }
      },
      openPoster(detail) {
        host.triggerEvent("openposter", detail);
      }
    }
  );
  host.setData(flow.getState());
  return flow;
}
