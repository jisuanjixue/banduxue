// Production WeChat Mini Program adapter wiring SchoolHomeworkFlow into
// components/tutor-homework-panel without leaking ApiClient or wx.* into the module.

import {
  createSchoolHomeworkFlow,
  SchoolHomeworkBackendPort,
  SchoolHomeworkFlow,
  SchoolHomeworkViewState
} from "../modules/school-homework-flow";
import { ApiClient } from "../services/api";
import { showConfirm } from "../utils/feedback";
import { wechatDevice } from "./wechat-device";

export interface WechatSchoolHomeworkHost {
  setData(patch: Partial<SchoolHomeworkViewState>): void;
}

const wechatSchoolHomeworkBackend: SchoolHomeworkBackendPort = {
  fetchSchoolHomeworkLists: (params) => ApiClient.fetchTutorSchoolHomeworkLists(params),
  addSchoolHomeworkItem: (payload) => ApiClient.addSchoolHomeworkItem(payload),
  parseHomeworkNoticePhoto: (params) => ApiClient.parseHomeworkNoticePhoto(params),
  saveSchoolHomeworkList: (payload) => ApiClient.saveSchoolHomeworkList(payload),
  deleteSchoolHomeworkItem: (itemId) => ApiClient.deleteSchoolHomeworkItem(itemId)
};

// Mounts SchoolHomeworkFlow onto a WeChat Component host and pushes initial view state.
export function mountWechatSchoolHomeworkFlow(host: WechatSchoolHomeworkHost): SchoolHomeworkFlow {
  const flow = createSchoolHomeworkFlow(
    {
      backend: wechatSchoolHomeworkBackend,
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
