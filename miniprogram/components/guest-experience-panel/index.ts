import { ENV_CONFIG } from "../../config/env";
import { ApiClient, ApiRequestError } from "../../services/api";
import { SessionService } from "../../services/session";
import {
  GuestDiagnosisItem,
  GuestReferrerBanner,
  GuestTrialPassItem,
  OpenCampusOption,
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
    claimingPass: false,
    authenticated: false,
    phoneMasked: "",
    quotaLimit: 2,
    usedCount: 0,
    remainingQuota: 2,
    quotaExhausted: false,
    referrer: null as GuestReferrerBanner | null,
    referralInput: null as ReferralAttributionInput | null,
    diagnoses: [] as GuestDiagnosisItem[],
    gradeOptions: GRADE_OPTIONS,
    selectedGrade: 3,
    campuses: [] as OpenCampusOption[],
    defaultCampusId: 0,
    trialPasses: [] as GuestTrialPassItem[],
    trialGuideHighlighted: false,
    autoClaimNonce: 0,
    passExternalErrorMessage: "",
    passExternalNoticeMessage: "",
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin,
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    attached() {
      const host = this as unknown as {
        _pendingWorkspaceSyncAfterClaim: boolean;
        _pendingLandingRefresh: boolean;
      };
      host._pendingWorkspaceSyncAfterClaim = false;
      host._pendingLandingRefresh = false;
      this.loadLanding();
    },
    detached() {
      getComponentAsyncController(this, "_landingController").dispose();
      getComponentAsyncController(this).dispose();
    }
  },

  observers: {
    "refreshNonce, referralCode, referralScene"() {
      // Never interrupt an active phone-auth, photo-upload, or TrialPass-claim mutation when
      // wx.chooseMedia triggers Page.onShow -> guestRefreshNonce increment; defer and replay once idle.
      if (this.data.busy || this.data.authorizing || this.data.claimingPass) {
        (this as unknown as { _pendingLandingRefresh: boolean })._pendingLandingRefresh = true;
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
        onStart: () => this.setData({ loading: true, errorMessage: "", referralInput: referral }),
        task: () => ApiClient.fetchGuestLanding(referral || undefined),
        onSuccess: (payload) => {
          // If the server rejected a pending referral as invalid/archived, clear it so a later
          // valid referral link can still be captured cleanly.
          let nextReferral = referral;
          if (!payload.authenticated && referral && !payload.referrer) {
            SessionService.clearPendingReferral();
            nextReferral = null;
          }

          this.setData({
            authenticated: payload.authenticated,
            phoneMasked: payload.phone_masked || "",
            quotaLimit: payload.quota_limit,
            usedCount: payload.used_count,
            remainingQuota: payload.remaining_quota,
            quotaExhausted: payload.quota_exhausted,
            referrer: payload.referrer,
            referralInput: nextReferral,
            diagnoses: payload.diagnoses || [],
            campuses: payload.campuses || [],
            defaultCampusId: payload.default_campus_id || 0,
            trialPasses: payload.trial_passes || []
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

    onTrialPassClaimingChange(event: WechatMiniprogram.CustomEvent<{ claiming: boolean }>) {
      const claiming = Boolean(event.detail?.claiming);
      this.setData({ claimingPass: claiming });
      if (claiming) {
        return;
      }

      const host = this as unknown as {
        _pendingWorkspaceSyncAfterClaim: boolean;
        _pendingLandingRefresh: boolean;
      };
      if (host._pendingWorkspaceSyncAfterClaim) {
        host._pendingWorkspaceSyncAfterClaim = false;
        host._pendingLandingRefresh = false;
        // Notify workspace AFTER auto-claim settles so landing sync loads real quota & new voucher.
        this.triggerEvent("sessionchanged");
        return;
      }
      if (host._pendingLandingRefresh) {
        host._pendingLandingRefresh = false;
        this.loadLanding();
      }
    },

    onTrialPassClaimed(
      event: WechatMiniprogram.CustomEvent<{
        trialPass: GuestTrialPassItem;
        referrer: GuestReferrerBanner | null;
      }>
    ) {
      const trialPass = event.detail?.trialPass;
      if (!trialPass) {
        return;
      }
      const nextPasses = [
        trialPass,
        ...this.data.trialPasses.filter((p) => p.id !== trialPass.id)
      ];
      this.setData({
        trialPasses: nextPasses,
        referrer: event.detail?.referrer || this.data.referrer
      });
    },

    async onTrialPassPhoneAuth(
      event: WechatMiniprogram.CustomEvent<{ phoneCode?: string; hasFilledForm?: boolean }>
    ) {
      const phoneCode = event.detail?.phoneCode;
      if (!phoneCode) {
        return;
      }
      await this.authorizeGuestPhone(phoneCode, {
        fromTrialPassCard: true,
        hasFilledForm: Boolean(event.detail?.hasFilledForm)
      });
    },

    async onGetPhoneNumber(event: WechatMiniprogram.CustomEvent<PhoneNumberEventDetail>) {
      const phoneCode = event.detail?.code;
      if (!phoneCode) {
        this.setData({ errorMessage: "您取消了手机号授权，授权后即可体验免费 AI 诊断并领取试托卡" });
        return;
      }
      await this.authorizeGuestPhone(phoneCode, { fromTrialPassCard: false, hasFilledForm: false });
    },

    async onDevMockGuestAuth(event: WechatMiniprogram.TouchEvent) {
      const phone = String(event.currentTarget.dataset.phone || "13911112222");
      await this.authorizeGuestPhone(`mock_phone:${phone}`, {
        fromTrialPassCard: false,
        hasFilledForm: false
      });
    },

    async authorizeGuestPhone(
      phoneCode: string,
      options: { fromTrialPassCard: boolean; hasFilledForm: boolean }
    ) {
      if (this.data.authorizing) {
        return;
      }
      const referral = this.buildReferralInput();
      let shouldRefreshWorkspace = false;
      let authenticatedAsGuest = false;
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () =>
          this.setData({
            authorizing: true,
            errorMessage: "",
            noticeMessage: "",
            passExternalErrorMessage: "",
            passExternalNoticeMessage: "",
            referralInput: referral
          }),
        task: () => SessionService.loginWithPhoneCode(phoneCode, referral),
        onSuccess: (session) => {
          shouldRefreshWorkspace = true;
          if (session.user.active_role !== "guest") {
            wx.showToast({ title: `欢迎回来，已进入${session.user.active_role_label}`, icon: "none" });
            return;
          }
          authenticatedAsGuest = true;
          if (options.fromTrialPassCard) {
            this.setData({
              authenticated: true,
              phoneMasked: session.user.masked_phone,
              passExternalNoticeMessage: "手机号授权成功！"
            });
          } else {
            this.setData({
              authenticated: true,
              phoneMasked: session.user.masked_phone,
              noticeMessage: "手机号授权成功！现在可以拍照免费体验 AI 诊断，或直接领取线下《试托体验卡》。"
            });
          }
        },
        onError: (error) => {
          const msg = formatApiError(error, "手机号授权失败，请稍后重试");
          if (options.fromTrialPassCard) {
            this.setData({ passExternalErrorMessage: msg });
          } else {
            this.setData({ errorMessage: msg });
          }
        },
        onFinally: () => this.setData({ authorizing: false })
      });

      // Defer workspace sessionchanged until auto-claim finishes so loadLanding() never races
      // with or gets silently swallowed during TrialPass creation.
      if (authenticatedAsGuest && options.fromTrialPassCard && options.hasFilledForm) {
        (this as unknown as { _pendingWorkspaceSyncAfterClaim: boolean })._pendingWorkspaceSyncAfterClaim =
          true;
        this.setData({
          claimingPass: true,
          autoClaimNonce: this.data.autoClaimNonce + 1
        });
        return;
      }

      if (authenticatedAsGuest && options.fromTrialPassCard) {
        this.setData({ autoClaimNonce: this.data.autoClaimNonce + 1 });
      }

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
        noticeMessage: "请在下方填写孩子信息，一键领取带电子核销码的《试托体验卡》。"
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
