// Production WeChat Mini Program adapter wiring CampusIncentivesFlow into
// components/manager-incentives-card without leaking ApiClient into the module.

import {
  CampusIncentivesBackendPort,
  CampusIncentivesFlow,
  CampusIncentivesViewState,
  createCampusIncentivesFlow
} from "../modules/campus-incentives-flow";
import { ApiClient } from "../services/api";

export interface WechatCampusIncentivesHost {
  setData(patch: Partial<CampusIncentivesViewState>): void;
}

const wechatCampusIncentivesBackend: CampusIncentivesBackendPort = {
  fetchCampusHabitRules: (campusId) => ApiClient.fetchCampusHabitRules(campusId),
  fetchCampusHonorBadges: (campusId) => ApiClient.fetchCampusHonorBadges(campusId),
  createCampusHabitRule: (campusId, payload) => ApiClient.createCampusHabitRule(campusId, payload),
  updateCampusHabitRule: (campusId, id, payload) =>
    ApiClient.updateCampusHabitRule(campusId, id, payload),
  deleteCampusHabitRule: (campusId, id) => ApiClient.deleteCampusHabitRule(campusId, id),
  createCampusHonorBadge: (campusId, payload) => ApiClient.createCampusHonorBadge(campusId, payload),
  updateCampusHonorBadge: (campusId, id, payload) =>
    ApiClient.updateCampusHonorBadge(campusId, id, payload),
  deleteCampusHonorBadge: (campusId, id) => ApiClient.deleteCampusHonorBadge(campusId, id)
};

// Mounts CampusIncentivesFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatCampusIncentivesFlow(
  host: WechatCampusIncentivesHost
): CampusIncentivesFlow {
  const flow = createCampusIncentivesFlow(wechatCampusIncentivesBackend, {
    render(patch) {
      if (Object.keys(patch).length > 0) {
        host.setData(patch);
      }
    }
  });
  host.setData(flow.getState());
  return flow;
}
