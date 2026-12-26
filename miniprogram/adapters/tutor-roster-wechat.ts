// Production WeChat Mini Program adapter wiring TutorRosterFlow into
// components/tutor-roster-panel without leaking ApiClient or wx.* into the module.

import {
  createTutorRosterFlow,
  TutorRosterBackendPort,
  TutorRosterFlow,
  TutorRosterViewState
} from "../modules/tutor-roster-flow";
import { ApiClient } from "../services/api";
import { ShareSheetPayload } from "../types/share";

export interface WechatTutorRosterHost {
  setData(patch: Partial<TutorRosterViewState>): void;
  triggerEvent(name: string, detail?: unknown): void;
}

const wechatTutorRosterBackend: TutorRosterBackendPort = {
  fetchTutorAttendances: (params) => ApiClient.fetchTutorAttendances(params),
  checkInStudents: (payload) => ApiClient.checkInStudents(payload),
  checkOutStudents: (payload) => ApiClient.checkOutStudents(payload),
  issuePrimaryParentInvitation: (studentId) => ApiClient.issuePrimaryParentInvitation(studentId),
  acknowledgeNextDayNote: (reportId) => ApiClient.acknowledgeNextDayNote(reportId)
};

// Mounts TutorRosterFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatTutorRosterFlow(host: WechatTutorRosterHost): TutorRosterFlow {
  const flow = createTutorRosterFlow(wechatTutorRosterBackend, {
    render(patch) {
      if (Object.keys(patch).length > 0) {
        host.setData(patch);
      }
    },
    openShare(payload: ShareSheetPayload) {
      host.triggerEvent("openshare", { payload });
    }
  });
  host.setData(flow.getState());
  return flow;
}
