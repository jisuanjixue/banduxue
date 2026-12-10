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
import { buildCode39SvgDataUri } from "../../utils/barcode";
import { previewSinglePhoto } from "../../utils/mistakes";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

const GRADE_OPTIONS = [1, 2, 3, 4, 5, 6];

interface GuestTrialPassViewItem extends GuestTrialPassItem {
  barcode_uri: string;
}

function decorateTrialPasses(passes: GuestTrialPassItem[]): GuestTrialPassViewItem[] {
  return passes.map((p) => ({
    ...p,
    barcode_uri: buildCode39SvgDataUri(p.code)
  }));
}

interface PhoneNumberEventDetail {
  code?: string;
  errMsg?: string;
}

function formatLocalIsoDate(offsetDays = 0): string {
  const date = new Date();
  date.setDate(date.getDate() + offsetDays);
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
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
    // TrialPass claim & electronic voucher state
    campuses: [] as OpenCampusOption[],
    campusNames: [] as string[],
    selectedCampusIndex: 0,
    selectedCampusId: 0,
    trialPasses: [] as GuestTrialPassViewItem[],
    showClaimFormWhenHasPass: false,
    passChildNickname: "",
    passSchoolName: "",
    passGrade: 3,
    plannedVisitDate: "",
    minVisitDate: "",
    maxVisitDate: "",
    claimingPass: false,
    passErrorMessage: "",
    passNoticeMessage: "",
    trialGuideHighlighted: false,
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin,
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    attached() {
      this.setData({
        plannedVisitDate: formatLocalIsoDate(1),
        minVisitDate: formatLocalIsoDate(0),
        maxVisitDate: formatLocalIsoDate(60)
      });
      this.loadLanding();
    },
    detached() {
      getComponentAsyncController(this, "_landingController").dispose();
      getComponentAsyncController(this, "_trialPassController").dispose();
      getComponentAsyncController(this).dispose();
    }
  },

  observers: {
    "refreshNonce, referralCode, referralScene"() {
      // Never interrupt an active phone-auth, photo-upload, or TrialPass-claim mutation when
      // wx.chooseMedia triggers Page.onShow -> guestRefreshNonce increment.
      if (this.data.busy || this.data.authorizing || this.data.claimingPass) {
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
          const campuses = payload.campuses || [];
          const campusNames = campuses.map((c) => c.name);
          const preferredId =
            this.data.selectedCampusId && campuses.some((c) => c.id === this.data.selectedCampusId)
              ? this.data.selectedCampusId
              : payload.default_campus_id || (campuses[0] ? campuses[0].id : 0);
          const campusIdx = Math.max(
            0,
            campuses.findIndex((c) => c.id === preferredId)
          );

          this.setData({
            authenticated: payload.authenticated,
            phoneMasked: payload.phone_masked || "",
            quotaLimit: payload.quota_limit,
            usedCount: payload.used_count,
            remainingQuota: payload.remaining_quota,
            quotaExhausted: payload.quota_exhausted,
            referrer: payload.referrer,
            diagnoses: payload.diagnoses || [],
            campuses,
            campusNames,
            selectedCampusIndex: campusIdx,
            selectedCampusId: campuses[campusIdx] ? campuses[campusIdx].id : 0,
            trialPasses: decorateTrialPasses(payload.trial_passes || [])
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
        this.setData({ selectedGrade: grade, passGrade: grade });
      }
    },

    onPickPassGrade(event: WechatMiniprogram.BaseEvent) {
      const grade = Number(event.currentTarget.dataset.grade || 3);
      if (grade >= 1 && grade <= 6) {
        this.setData({ passGrade: grade, passErrorMessage: "" });
      }
    },

    onPassNicknameInput(event: WechatMiniprogram.Input) {
      this.setData({ passChildNickname: event.detail.value || "", passErrorMessage: "" });
    },

    onPassSchoolInput(event: WechatMiniprogram.Input) {
      this.setData({ passSchoolName: event.detail.value || "", passErrorMessage: "" });
    },

    onPassCampusChange(event: WechatMiniprogram.PickerChange) {
      const idx = Number(event.detail.value || 0);
      const campus = this.data.campuses[idx];
      if (campus) {
        this.setData({
          selectedCampusIndex: idx,
          selectedCampusId: campus.id,
          passErrorMessage: ""
        });
      }
    },

    onPassDateChange(event: WechatMiniprogram.PickerChange) {
      this.setData({
        plannedVisitDate: String(event.detail.value || this.data.plannedVisitDate),
        passErrorMessage: ""
      });
    },

    onToggleExtraClaimForm() {
      this.setData({
        showClaimFormWhenHasPass: !this.data.showClaimFormWhenHasPass,
        passErrorMessage: "",
        passNoticeMessage: ""
      });
    },

    onCopyPassCode(event: WechatMiniprogram.BaseEvent) {
      const code = String(event.currentTarget.dataset.code || "");
      if (!code) {
        return;
      }
      wx.setClipboardData({
        data: code,
        success: () => {
          wx.showToast({ title: `核销码 ${code} 已复制`, icon: "none" });
        }
      });
    },

    async onClaimTrialPass() {
      if (!this.data.authenticated) {
        this.setData({ passErrorMessage: "请先一键授权微信手机号，再领取电子《试托体验卡》" });
        return;
      }
      if (this.data.claimingPass) {
        return;
      }

      const childNickname = this.data.passChildNickname.trim();
      const schoolName = this.data.passSchoolName.trim();
      const campusId = this.data.selectedCampusId;
      const visitDate = this.data.plannedVisitDate.trim();

      if (!childNickname) {
        this.setData({ passErrorMessage: "请填写孩子小名或昵称" });
        return;
      }
      if (!schoolName) {
        this.setData({ passErrorMessage: "请填写孩子就读小学名称" });
        return;
      }
      if (!campusId) {
        this.setData({ passErrorMessage: "暂无可预约校区，请联系校区老师" });
        return;
      }

      const referral = this.buildReferralInput();
      await getComponentAsyncController(this, "_trialPassController").run({
        getContextKey: () => this.contextKey(),
        onStart: () =>
          this.setData({ claimingPass: true, passErrorMessage: "", passNoticeMessage: "" }),
        task: () =>
          ApiClient.claimGuestTrialPass({
            child_nickname: childNickname,
            school_name: schoolName,
            grade: this.data.passGrade,
            campus_id: campusId,
            planned_visit_date: visitDate,
            referral_code: referral?.referral_code,
            scene: referral?.scene,
            referrer_parent_id: referral?.referrer_parent_id,
            referrer_student_id: referral?.referrer_student_id
          }),
        onSuccess: ({ lead, trial_pass }) => {
          const nextPasses = decorateTrialPasses([
            trial_pass,
            ...this.data.trialPasses.filter((p) => p.id !== trial_pass.id)
          ]);
          this.setData({
            trialPasses: nextPasses,
            referrer: lead.referrer || this.data.referrer,
            showClaimFormWhenHasPass: false,
            passChildNickname: "",
            passNoticeMessage: `电子《试托体验卡》领取成功！核销码 ${trial_pass.code}，已实时同步校区店长。`
          });
          wx.showToast({ title: "《试托体验卡》领取成功", icon: "none" });
        },
        onError: (error) => {
          this.setData({
            passErrorMessage: formatApiError(error, "领取《试托体验卡》失败，请检查填写信息后重试")
          });
        },
        onFinally: () => this.setData({ claimingPass: false })
      });
    },

    async onGetPhoneNumber(event: WechatMiniprogram.CustomEvent<PhoneNumberEventDetail>) {
      const phoneCode = event.detail?.code;
      if (!phoneCode) {
        this.setData({ errorMessage: "您取消了手机号授权，授权后即可体验免费 AI 诊断并领取试托卡" });
        return;
      }
      await this.authorizeGuestPhone(phoneCode, { fromTrialPassCard: false });
    },

    async onGetPhoneNumberAndClaim(event: WechatMiniprogram.CustomEvent<PhoneNumberEventDetail>) {
      const phoneCode = event.detail?.code;
      if (!phoneCode) {
        this.setData({ passErrorMessage: "您取消了手机号授权，授权后即可立即领取电子《试托体验卡》" });
        return;
      }
      await this.authorizeGuestPhone(phoneCode, { fromTrialPassCard: true });
    },

    async onDevMockGuestAuth(event: WechatMiniprogram.TouchEvent) {
      const phone = String(event.currentTarget.dataset.phone || "13911112222");
      await this.authorizeGuestPhone(`mock_phone:${phone}`, { fromTrialPassCard: false });
    },

    async authorizeGuestPhone(phoneCode: string, options: { fromTrialPassCard: boolean }) {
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
            passErrorMessage: "",
            passNoticeMessage: ""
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
              passNoticeMessage: "手机号授权成功！"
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
            this.setData({ passErrorMessage: msg });
          } else {
            this.setData({ errorMessage: msg });
          }
        },
        onFinally: () => this.setData({ authorizing: false })
      });

      // If initiated from the TrialPass CTA and the visitor already filled the form, auto-claim immediately.
      if (authenticatedAsGuest && options.fromTrialPassCard) {
        const hasFilledForm =
          this.data.passChildNickname.trim().length > 0 &&
          this.data.passSchoolName.trim().length > 0 &&
          this.data.selectedCampusId > 0;
        if (hasFilledForm) {
          await this.onClaimTrialPass();
        } else {
          this.setData({
            passNoticeMessage: "手机号授权成功！请补充孩子小名与就读小学后点击下方按钮立即领卡。"
          });
        }
      }

      // Notify parent workspace AFTER authorizing & optional auto-claim settle.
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
