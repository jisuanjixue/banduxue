// Production WeChat Mini Program adapter wiring ManagerOrgFlow into
// components/manager-org-panel without leaking ApiClient or wx.* into the module.

import {
  createManagerOrgFlow,
  ManagerOrgBackendPort,
  ManagerOrgFlow,
  ManagerOrgViewState
} from "../modules/manager-org-flow";
import { ApiClient } from "../services/api";
import { showToast } from "../utils/feedback";

export interface WechatManagerOrgHost {
  setData(patch: Partial<ManagerOrgViewState>): void;
  triggerEvent(name: string, detail?: unknown): void;
}

const wechatManagerOrgBackend: ManagerOrgBackendPort = {
  fetchCampuses: () => ApiClient.fetchCampuses(),
  fetchSchoolClasses: (campusId) => ApiClient.fetchSchoolClasses(campusId),
  fetchCareGroups: (campusId) => ApiClient.fetchCareGroups(campusId),
  fetchTutorAssignments: (campusId) => ApiClient.fetchTutorAssignments(campusId),
  createCampus: (payload) => ApiClient.createCampus(payload),
  updateCampus: (id, payload) => ApiClient.updateCampus(id, payload),
  createSchoolClass: (campusId, payload) => ApiClient.createSchoolClass(campusId, payload),
  updateSchoolClass: (id, payload) => ApiClient.updateSchoolClass(id, payload),
  createCareGroup: (campusId, payload) => ApiClient.createCareGroup(campusId, payload),
  updateCareGroup: (id, payload) => ApiClient.updateCareGroup(id, payload),
  createTutorAssignment: (payload) => ApiClient.createTutorAssignment(payload),
  updateTutorAssignment: (id, payload) => ApiClient.updateTutorAssignment(id, payload)
};

// Mounts ManagerOrgFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatManagerOrgFlow(host: WechatManagerOrgHost): ManagerOrgFlow {
  const flow = createManagerOrgFlow(
    {
      backend: wechatManagerOrgBackend,
      showToast
    },
    {
      render(patch) {
        if (Object.keys(patch).length > 0) {
          host.setData(patch);
        }
      },
      notifySessionChanged() {
        host.triggerEvent("sessionchanged");
      }
    }
  );
  host.setData(flow.getState());
  return flow;
}
