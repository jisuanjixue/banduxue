import {
  createGuestFlow,
  GuestBackendPort,
  GuestDevicePort,
  GuestFlow,
  GuestViewState
} from "../modules/guest-flow";
import { ApiClient } from "../services/api";
import { SessionService } from "../services/session";
import { showToast } from "../utils/feedback";
import { wechatDevice } from "./wechat-device";

export interface WechatGuestFlowHost {
  setData(data: Partial<GuestViewState>): void;
  triggerEvent(name: string, detail?: unknown): void;
}

const wechatBackendAdapter: GuestBackendPort = {
  fetchLanding: (referral) => ApiClient.fetchGuestLanding(referral),
  loginWithPhone: (phoneCode, referral) => SessionService.loginWithPhoneCode(phoneCode, referral),
  uploadDiagnosis: (params) => ApiClient.uploadGuestDiagnosisPhoto(params),
  fetchDiagnosis: (diagnosisId) => ApiClient.fetchGuestDiagnosis(diagnosisId),
  claimTrialPass: (input) => ApiClient.claimGuestTrialPass(input),
  getPendingReferral: () => SessionService.getPendingReferral(),
  clearPendingReferral: () => SessionService.clearPendingReferral()
};

const wechatDeviceAdapter: GuestDevicePort = {
  chooseImage: async () => {
    const res = await wechatDevice.pickImage();
    return res.status === "picked" ? res.filePath : null;
  },
  copyText: async (text) => {
    await wechatDevice.copyText(text);
  },
  toast: (title) => {
    showToast(title);
  },
  scrollTo: (selector) => {
    void wechatDevice.scrollTo(selector);
  },
  previewImage: (url) => {
    void wechatDevice.previewImages(url);
  }
};

// Production WeChat Mini Program adapter wiring GuestFlow into guest-experience-panel.
export function mountWechatGuestFlow(host: WechatGuestFlowHost): GuestFlow {
  const flow = createGuestFlow(
    { backend: wechatBackendAdapter, device: wechatDeviceAdapter },
    {
      onStateChange(_state, patch) {
        if (Object.keys(patch).length > 0) {
          host.setData(patch);
        }
      },
      onSessionChanged() {
        host.triggerEvent("sessionchanged");
      }
    }
  );
  host.setData(flow.getState());
  return flow;
}
