// Production WeChat Mini Program adapter wiring DailyReportFlow into
// components/tutor-daily-report-drawer without leaking ApiClient or wx.* into the module.

import {
  createDailyReportFlow,
  DailyReportBackendPort,
  DailyReportFlow,
  DailyReportViewState
} from "../modules/daily-report-flow";
import { ApiClient } from "../services/api";
import { ShareSheetPayload } from "../types/share";
import { wechatDevice } from "./wechat-device";

export interface WechatDailyReportHost {
  setData(patch: Partial<DailyReportViewState>): void;
  triggerEvent(name: string, detail?: unknown): void;
}

const wechatDailyReportBackend: DailyReportBackendPort = {
  fetchDailyReport: (studentId, date) => ApiClient.fetchStaffDailyReport(studentId, date),
  uploadPhoto: (studentId, params) => ApiClient.uploadDailyReportPhoto(studentId, params),
  updatePhotoFlags: (studentId, photoId, payload) =>
    ApiClient.updateDailyReportPhoto(studentId, photoId, payload),
  deletePhoto: (studentId, photoId) => ApiClient.deleteDailyReportPhoto(studentId, photoId),
  uploadVoice: (studentId, params) => ApiClient.uploadDailyReportVoice(studentId, params),
  generateDraft: (studentId, payload) => ApiClient.generateDailyReportDraft(studentId, payload),
  applyStandardTemplate: (studentId, reportDate) =>
    ApiClient.applyDailyReportTemplate(studentId, reportDate),
  confirmSend: (studentId, payload) => ApiClient.confirmSendDailyReport(studentId, payload),
  updateMistakeStatus: (studentId, mistakeId, status) =>
    ApiClient.updateStaffMistakeStatus(studentId, mistakeId, status)
};

// Mounts DailyReportFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatDailyReportFlow(host: WechatDailyReportHost): DailyReportFlow {
  const flow = createDailyReportFlow(
    { backend: wechatDailyReportBackend, device: wechatDevice },
    {
      render(patch) {
        if (Object.keys(patch).length > 0) {
          host.setData(patch);
        }
      },
      notifyUpdated() {
        host.triggerEvent("updated");
      },
      requestClose() {
        host.triggerEvent("close");
      },
      openShare(payload: ShareSheetPayload) {
        host.triggerEvent("openshare", { payload });
      }
    }
  );
  host.setData(flow.getState());
  return flow;
}
