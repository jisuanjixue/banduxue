// Production WeChat Mini Program adapter wiring ManagerStudentsFlow into
// components/manager-students-panel without leaking ApiClient or wx.* into the module.

import {
  createManagerStudentsFlow,
  ManagerStudentsBackendPort,
  ManagerStudentsFlow,
  ManagerStudentsViewState
} from "../modules/manager-students-flow";
import { ApiClient } from "../services/api";
import { ShareSheetPayload } from "../types/share";
import { showConfirm, showToast } from "../utils/feedback";

export interface WechatManagerStudentsHost {
  setData(patch: Partial<ManagerStudentsViewState>): void;
  triggerEvent(name: string, detail?: unknown): void;
}

const wechatManagerStudentsBackend: ManagerStudentsBackendPort = {
  fetchCampuses: () => ApiClient.fetchCampuses(),
  fetchCareGroups: (campusId) => ApiClient.fetchCareGroups(campusId),
  fetchSchoolClasses: (campusId) => ApiClient.fetchSchoolClasses(campusId),
  fetchManagerStudents: (filters) => ApiClient.fetchManagerStudents(filters),
  createStudent: (payload) => ApiClient.createStudent(payload),
  updateStudent: (id, payload) => ApiClient.updateStudent(id, payload),
  renewStudent: (id, payload) => ApiClient.renewStudent(id, payload),
  archiveStudent: (id) => ApiClient.archiveStudent(id),
  issuePrimaryParentInvitation: (studentId) => ApiClient.issuePrimaryParentInvitation(studentId)
};

// Mounts ManagerStudentsFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatManagerStudentsFlow(
  host: WechatManagerStudentsHost
): ManagerStudentsFlow {
  const flow = createManagerStudentsFlow(
    {
      backend: wechatManagerStudentsBackend,
      feedback: { showConfirm, showToast }
    },
    {
      render(patch) {
        if (Object.keys(patch).length > 0) {
          host.setData(patch);
        }
      },
      openShare(payload: ShareSheetPayload) {
        host.triggerEvent("openshare", { payload });
      }
    }
  );
  host.setData(flow.getState());
  return flow;
}
