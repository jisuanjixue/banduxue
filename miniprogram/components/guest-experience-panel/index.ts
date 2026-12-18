import { mountWechatGuestFlow } from "../../adapters/guest-wechat";
import { ENV_CONFIG } from "../../config/env";
import { GuestFlow, TrialPassCardView, TrialPassIntent } from "../../modules/guest-flow";
import { GuestDiagnosisItem, GuestReferrerBanner } from "../../types/acquisition";

interface PhoneNumberEventDetail {
  code?: string;
  errMsg?: string;
}

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    },
    referralCode: {
      type: String,
      value: ""
    },
    referralScene: {
      type: String,
      value: ""
    }
  },

  data: {
    loading: false,
    hasLoadedLanding: false,
    busy: false,
    authorizing: false,
    authenticated: false,
    phoneMasked: "",
    quotaLimit: 2,
    usedCount: 0,
    remainingQuota: 2,
    quotaExhausted: false,
    referrer: null as GuestReferrerBanner | null,
    diagnoses: [] as GuestDiagnosisItem[],
    gradeOptions: [1, 2, 3, 4, 5, 6],
    selectedGrade: 3,
    noticeMessage: "",
    errorMessage: "",
    pass: null as TrialPassCardView | null,
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin
  },

  lifetimes: {
    attached() {
      const host = this as unknown as { _flow?: GuestFlow };
      host._flow = mountWechatGuestFlow(this);
      host._flow.syncRoute({
        refreshNonce: this.properties.refreshNonce,
        referralCode: this.properties.referralCode,
        referralScene: this.properties.referralScene
      });
    },
    detached() {
      const host = this as unknown as { _flow?: GuestFlow };
      host._flow?.dispose();
      host._flow = undefined;
    }
  },

  observers: {
    loading(isLoading: boolean) {
      const self = this as unknown as { _sawLandingLoading?: boolean };
      if (isLoading) {
        self._sawLandingLoading = true;
      } else if (self._sawLandingLoading && !this.data.hasLoadedLanding) {
        this.setData({ hasLoadedLanding: true });
      }
    },
    "refreshNonce, referralCode, referralScene"() {
      const host = this as unknown as { _flow?: GuestFlow };
      host._flow?.syncRoute({
        refreshNonce: this.properties.refreshNonce,
        referralCode: this.properties.referralCode,
        referralScene: this.properties.referralScene
      });
    }
  },

  methods: {
    flow(): GuestFlow | undefined {
      return (this as unknown as { _flow?: GuestFlow })._flow;
    },

    onPickGrade(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.dispatch({
        type: "diagnosisGrade",
        grade: Number(event.currentTarget.dataset.grade || 3)
      });
    },

    onGetPhoneNumber(event: WechatMiniprogram.CustomEvent<PhoneNumberEventDetail>) {
      this.flow()?.dispatch({
        type: "diagnosisPhoneAuth",
        phoneCode: event.detail?.code
      });
    },

    onDevMockGuestAuth(event: WechatMiniprogram.TouchEvent) {
      const phone = String(event.currentTarget.dataset.phone || "13911112222");
      this.flow()?.dispatch({
        type: "diagnosisPhoneAuth",
        phoneCode: `mock_phone:${phone}`
      });
    },

    onUploadDiagnosisPhoto() {
      this.flow()?.dispatch({ type: "diagnosisUpload" });
    },

    onPreviewDiagnosisPhoto(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.dispatch({
        type: "diagnosisPreviewPhoto",
        url: String(event.currentTarget.dataset.url || "")
      });
    },

    onFocusTrialPassGuide() {
      this.flow()?.dispatch({ type: "focusTrialPass" });
    },

    onPassIntent(event: WechatMiniprogram.CustomEvent<TrialPassIntent>) {
      if (event.detail) {
        this.flow()?.dispatch(event.detail);
      }
    },

    onOpenStaffLogin() {
      wx.navigateTo({ url: "/pages/login/index" });
    },

    onOpenAccountSwitch() {
      wx.navigateTo({ url: "/pages/role-switch/index" });
    }
  }
});
