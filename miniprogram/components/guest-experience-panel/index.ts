import { ENV_CONFIG } from "../../config/env";
import { ApiClient, ApiRequestError } from "../../services/api";
import { SessionService } from "../../services/session";
import {
  GuestDiagnosisItem,
  GuestReferrerBanner,
  ReferralAttributionInput
} from "../../types/acquisition";
import { previewSinglePhoto } from "../../utils/mistakes";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

const GRADE_OPTIONS = [1, 2, 3, 4, 5, 6];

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
    gradeOptions: GRADE_OPTIONS,
    selectedGrade: 3,
    trialGuideHighlighted: false,
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin,
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    attached() {
      this.loadLanding();
    },
    detached() {
      getComponentAsyncController(this, "_landingController").dispose();
      getComponentAsyncController(this).dispose();
    }
  },

  observers: {
    "refreshNonce, referralCode, referralScene"() {
      // Never interrupt an active phone-auth or photo-upload mutation when wx.chooseMedia
      // triggers Page.onShow -> guestRefreshNonce increment.
      if (this.data.busy || this.data.authorizing) {
        return;
      }
      this.loadLanding();
    }
  },

  methods: {
    contextKey(): string {
      return `guest:${this.properties.referralCode || ""}:${this.properties.referralScene || ""}`;
    },

    buildReferralInput(): ReferralAttributionInput | null {
      const pending = SessionService.getPendingReferral();
      // Always prioritize the FIRST captured pending referral over later launch params.
      const referralCode = pending?.referral_code || this.properties.referralCode || "";
      const scene = pending?.scene || this.properties.referralScene || "";
      if (!referralCode && !scene && !pending?.referrer_parent_id) {
        return null;
      }
      return {
        referral_code: referralCode || undefined,
        scene: scene || undefined,
        referrer_parent_id: pending?.referrer_parent_id,
        referrer_student_id: pending?.referrer_student_id
      };
    },

    async loadLanding() {
      const referral = this.buildReferralInput();
      await getComponentAsyncController(this, "_landingController").run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ loading: true, errorMessage: "" }),
        task: () => ApiClient.fetchGuestLanding(referral || undefined),
        onSuccess: (payload) => {
          // If the server rejected a pending referral as invalid/archived, clear it so a later
          // valid referral link can still be captured cleanly.
          if (!payload.authenticated && referral && !payload.referrer) {
            SessionService.clearPendingReferral();
          }
          this.setData({
            authenticated: payload.authenticated,
            phoneMasked: payload.phone_masked || "",
            quotaLimit: payload.quota_limit,
            usedCount: payload.used_count,
            remainingQuota: payload.remaining_quota,
            quotaExhausted: payload.quota_exhausted,
            referrer: payload.referrer,
            diagnoses: payload.diagnoses || []
          });
          const pending = (payload.diagnoses || []).find(
            (d) => d.status === "queued" || d.status === "processing"
          );
          if (pending) {
            this.schedulePollDiagnosis(pending.id);
          }
        },
        onError: (error) => {
          this.setData({ errorMessage: formatApiError(error, "加载访客体验页失败，请稍后重试") });
        },
        onFinally: () => this.setData({ loading: false })
      });
    },

    schedulePollDiagnosis(diagnosisId: number) {
      getComponentAsyncController(this).poll({
        getContextKey: () => this.contextKey(),
        tick: () => ApiClient.fetchGuestDiagnosis(diagnosisId),
        shouldContinue: ({ diagnosis }) =>
          diagnosis.status === "queued" || diagnosis.status === "processing",
        onTick: ({ lead, diagnosis }) => {
          const updated = this.data.diagnoses.some((d) => d.id === diagnosis.id)
            ? this.data.diagnoses.map((d) => (d.id === diagnosis.id ? diagnosis : d))
            : [diagnosis, ...this.data.diagnoses];
          this.setData({
            usedCount: lead.diagnosis_used_count,
            quotaLimit: lead.diagnosis_quota_limit,
            remainingQuota: lead.remaining_quota,
            quotaExhausted: lead.quota_exhausted,
            referrer: lead.referrer || this.data.referrer,
            diagnoses: updated
          });
        },
        onComplete: ({ diagnosis }) => {
          if (diagnosis.status === "succeeded") {
            this.setData({
              noticeMessage: "AI 错题薄弱点诊断已完成，下滑查看错因分析与家庭陪伴建议。"
            });
          } else if (diagnosis.status === "failed") {
            this.setData({
              noticeMessage: "",
              errorMessage: diagnosis.error_message || "AI 诊断未能完成，请更换清晰照片重试。"
            });
          }
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "获取诊断结果失败，请稍后刷新查看")
          });
        },
        onTimeout: () => {
          this.setData({
            noticeMessage: "AI 仍在后台精细解析错题照片，请稍后下拉或刷新查看完整诊断结果。"
          });
        }
      });
    },

    onPickGrade(event: WechatMiniprogram.BaseEvent) {
      const grade = Number(event.currentTarget.dataset.grade || 3);
      if (grade >= 1 && grade <= 6) {
        this.setData({ selectedGrade: grade });
      }
    },

    async onGetPhoneNumber(event: WechatMiniprogram.CustomEvent<PhoneNumberEventDetail>) {
      const phoneCode = event.detail?.code;
      if (!phoneCode) {
        this.setData({ errorMessage: "您取消了手机号授权，授权后即可免费体验 2 次 AI 错题诊断" });
        return;
      }
      await this.authorizeGuestPhone(phoneCode);
    },

    async onDevMockGuestAuth(event: WechatMiniprogram.TouchEvent) {
      const phone = String(event.currentTarget.dataset.phone || "13911112222");
      await this.authorizeGuestPhone(`mock_phone:${phone}`);
    },

    async authorizeGuestPhone(phoneCode: string) {
      if (this.data.authorizing) {
        return;
      }
      const referral = this.buildReferralInput();
      let shouldRefreshWorkspace = false;
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ authorizing: true, errorMessage: "", noticeMessage: "" }),
        task: () => SessionService.loginWithPhoneCode(phoneCode, referral),
        onSuccess: (session) => {
          shouldRefreshWorkspace = true;
          if (session.user.active_role !== "guest") {
            wx.showToast({ title: `欢迎回来，已进入${session.user.active_role_label}`, icon: "none" });
            return;
          }
          this.setData({
            authenticated: true,
            phoneMasked: session.user.masked_phone,
            noticeMessage: "手机号授权成功！现在可以拍照上传孩子错题，立即免费体验 AI 薄弱点诊断。"
          });
        },
        onError: (error) => {
          this.setData({ errorMessage: formatApiError(error, "手机号授权失败，请稍后重试") });
        },
        onFinally: () => this.setData({ authorizing: false })
      });

      // Notify parent workspace AFTER authorizing is reset to false so guestRefreshNonce triggers one clean loadLanding().
      if (shouldRefreshWorkspace) {
        this.triggerEvent("sessionchanged");
      }
    },

    onUploadDiagnosisPhoto() {
      if (!this.data.authenticated) {
        this.setData({ errorMessage: "请先完成上方微信手机号一键授权，再拍照上传错题" });
        return;
      }
      if (this.data.quotaExhausted) {
        this.onFocusTrialPassGuide();
        return;
      }
      if (this.data.busy) {
        return;
      }

      const grade = this.data.selectedGrade;
      const referral = this.buildReferralInput();

      wx.chooseMedia({
        count: 1,
        mediaType: ["image"],
        sourceType: ["camera", "album"],
        sizeType: ["compressed"],
        success: async (res) => {
          const tempFilePath = res.tempFiles?.[0]?.tempFilePath;
          if (!tempFilePath) {
            return;
          }
          await getComponentAsyncController(this).run({
            getContextKey: () => this.contextKey(),
            onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
            task: () =>
              ApiClient.uploadGuestDiagnosisPhoto({
                filePath: tempFilePath,
                child_grade: grade,
                referral
              }),
            onSuccess: ({ lead, diagnosis }) => {
              const nextList = [
                diagnosis,
                ...this.data.diagnoses.filter((d) => d.id !== diagnosis.id)
              ];
              this.setData({
                usedCount: lead.diagnosis_used_count,
                quotaLimit: lead.diagnosis_quota_limit,
                remainingQuota: lead.remaining_quota,
                quotaExhausted: lead.quota_exhausted,
                referrer: lead.referrer || this.data.referrer,
                diagnoses: nextList,
                trialGuideHighlighted: lead.quota_exhausted,
                noticeMessage:
                  diagnosis.status === "succeeded"
                    ? `AI 错题诊断完成！当前剩余免费体验 ${lead.remaining_quota}/${lead.diagnosis_quota_limit} 次。`
                    : diagnosis.status === "failed"
                      ? diagnosis.error_message || "诊断未能完成，请更换清晰照片重试。"
                      : "错题照片已加密上传，AI 正在为您分析薄弱知识点与错因..."
              });
              if (diagnosis.status === "queued" || diagnosis.status === "processing") {
                this.schedulePollDiagnosis(diagnosis.id);
              }
            },
            onError: (error) => {
              if (error instanceof ApiRequestError && error.code === "guest_diagnosis_quota_exhausted") {
                this.setData({
                  remainingQuota: 0,
                  usedCount: this.data.quotaLimit,
                  quotaExhausted: true,
                  trialGuideHighlighted: true,
                  errorMessage: error.message
                });
                return;
              }
              this.setData({ errorMessage: formatApiError(error, "上传错题照片失败，请重试") });
            },
            onFinally: () => this.setData({ busy: false })
          });
        }
      });
    },

    onPreviewDiagnosisPhoto(event: WechatMiniprogram.BaseEvent) {
      previewSinglePhoto(String(event.currentTarget.dataset.url || ""));
    },

    onFocusTrialPassGuide() {
      this.setData({
        trialGuideHighlighted: true,
        noticeMessage: "欢迎领取线下《试托体验卡》，带孩子到校区实地体验晚托习惯辅导与错题巩固。"
      });
      wx.pageScrollTo({ selector: "#ge-trial-pass-card", duration: 300 });
    },

    onOpenStaffLogin() {
      wx.navigateTo({ url: "/pages/login/index" });
    },

    onOpenAccountSwitch() {
      wx.navigateTo({ url: "/pages/role-switch/index" });
    }
  }
});
