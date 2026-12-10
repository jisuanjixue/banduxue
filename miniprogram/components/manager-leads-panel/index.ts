import { ApiClient } from "../../services/api";
import {
  ManagerGuestLeadItem,
  ManagerGuestLeadsSummary,
  ManagerTrialPassItem,
  ManagerTrialPassesSummary,
  TrialPassStatus
} from "../../types/acquisition";
import { previewSinglePhoto } from "../../utils/mistakes";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

type ReferralFilterKey = "all" | "referred" | "organic";
type PassStatusFilterKey = "all" | TrialPassStatus;

const REFERRAL_FILTERS: Array<{ key: ReferralFilterKey; label: string }> = [
  { key: "all", label: "全部线索" },
  { key: "referred", label: "老家长推荐" },
  { key: "organic", label: "自然到访" }
];

const PASS_STATUS_FILTERS: Array<{ key: PassStatusFilterKey; label: string }> = [
  { key: "all", label: "全部" },
  { key: "issued", label: "待到店" },
  { key: "redeemed", label: "已到店核销" },
  { key: "converted", label: "已报名转化" }
];

const EXTEND_DAY_PRESETS = [0, 7, 15, 30];
const BONUS_POINT_PRESETS = [0, 20, 50];

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    // Upper half: TrialPass verification & referral conversion ledger
    passesLoading: false,
    passActionBusy: false,
    passErrorMessage: "",
    passNoticeMessage: "",
    passStatusOptions: PASS_STATUS_FILTERS,
    passStatusFilter: "all" as PassStatusFilterKey,
    verifyCodeInput: "",
    passSummary: {
      total_count: 0,
      issued_count: 0,
      redeemed_count: 0,
      converted_count: 0,
      referred_converted_count: 0
    } as ManagerTrialPassesSummary,
    trialPasses: [] as ManagerTrialPassItem[],
    // Conversion reward confirmation modal state
    convertingPass: null as ManagerTrialPassItem | null,
    extendDayPresets: EXTEND_DAY_PRESETS,
    bonusPointPresets: BONUS_POINT_PRESETS,
    convertExtendDays: 7,
    convertBonusPoints: 0,
    convertRewardNote: "",
    convertErrorMessage: "",
    // Lower half: GuestDiagnosis real-time phone leads feed
    loading: false,
    errorMessage: "",
    filterOptions: REFERRAL_FILTERS,
    referralFilter: "all" as ReferralFilterKey,
    summary: {
      total_leads_count: 0,
      diagnosed_leads_count: 0,
      referred_leads_count: 0,
      quota_exhausted_count: 0
    } as ManagerGuestLeadsSummary,
    leads: [] as ManagerGuestLeadItem[]
  },

  lifetimes: {
    attached() {
      this.loadTrialPasses();
      this.loadLeads();
    },
    detached() {
      getComponentAsyncController(this, "_passesController").dispose();
      getComponentAsyncController(this, "_passActionController").dispose();
      getComponentAsyncController(this).dispose();
    }
  },

  observers: {
    refreshNonce(val: number) {
      if (val > 0 && !this.data.passActionBusy) {
        this.loadTrialPasses();
        this.loadLeads();
      }
    }
  },

  methods: {
    contextKey(): string {
      return `manager-leads:${this.data.referralFilter}`;
    },

    passesContextKey(): string {
      return `manager-passes:${this.data.passStatusFilter}`;
    },

    async loadTrialPasses() {
      const status = this.data.passStatusFilter;
      await getComponentAsyncController(this, "_passesController").run({
        getContextKey: () => this.passesContextKey(),
        onStart: () => this.setData({ passesLoading: true, passErrorMessage: "" }),
        task: () => ApiClient.fetchManagerTrialPasses({ status }),
        onSuccess: (payload) => {
          this.setData({
            passSummary: payload.summary,
            trialPasses: payload.trial_passes || []
          });
        },
        onError: (error) => {
          this.setData({
            passErrorMessage: formatApiError(error, "加载《试托体验卡》台账失败")
          });
        },
        onFinally: () => this.setData({ passesLoading: false })
      });
    },

    async loadLeads() {
      const filter = this.data.referralFilter;
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ loading: true, errorMessage: "" }),
        task: () => ApiClient.fetchManagerGuestLeads({ referral_type: filter }),
        onSuccess: (payload) => {
          this.setData({
            summary: payload.summary,
            leads: payload.guest_leads || []
          });
        },
        onError: (error) => {
          this.setData({ errorMessage: formatApiError(error, "加载潜客手机号诊断线索失败") });
        },
        onFinally: () => this.setData({ loading: false })
      });
    },

    onSelectPassStatus(event: WechatMiniprogram.BaseEvent) {
      const key = String(event.currentTarget.dataset.key || "all") as PassStatusFilterKey;
      if (key === this.data.passStatusFilter) {
        return;
      }
      this.setData({ passStatusFilter: key });
      this.loadTrialPasses();
    },

    onVerifyCodeInput(event: WechatMiniprogram.Input) {
      this.setData({ verifyCodeInput: (event.detail.value || "").toUpperCase(), passErrorMessage: "" });
    },

    onScanVerifyCode() {
      if (this.data.passActionBusy) {
        return;
      }
      wx.scanCode({
        onlyFromCamera: false,
        success: (res) => {
          const code = String(res.result || "").trim().toUpperCase();
          if (!code) {
            this.setData({ passErrorMessage: "未识别到有效的电子核销码" });
            return;
          }
          this.setData({ verifyCodeInput: code });
          this.executeRedeemByCode(code);
        }
      });
    },

    onRedeemByCodeTap() {
      const code = this.data.verifyCodeInput.trim().toUpperCase();
      if (!code) {
        this.setData({ passErrorMessage: "请先输入或扫描潜客出示的电子核销码（如 TPxxxxxx）" });
        return;
      }
      this.executeRedeemByCode(code);
    },

    async executeRedeemByCode(code: string) {
      if (this.data.passActionBusy) {
        return;
      }
      await getComponentAsyncController(this, "_passActionController").run({
        getContextKey: () => "manager-pass-action",
        onStart: () =>
          this.setData({ passActionBusy: true, passErrorMessage: "", passNoticeMessage: "" }),
        task: () => ApiClient.redeemTrialPassByCode(code),
        onSuccess: ({ trial_pass }) => {
          this.setData({
            verifyCodeInput: "",
            passNoticeMessage: `核销码 ${trial_pass.code}（${trial_pass.child_nickname}）已确认到店核销！`
          });
          wx.showToast({ title: "已确认到店核销", icon: "none" });
          this.loadTrialPasses();
        },
        onError: (error) => {
          this.setData({
            passErrorMessage: formatApiError(error, "按核销码核销失败，请核对后重试")
          });
        },
        onFinally: () => this.setData({ passActionBusy: false })
      });
    },

    onRedeemPassTap(event: WechatMiniprogram.BaseEvent) {
      const passId = Number(event.currentTarget.dataset.id || 0);
      const childName = String(event.currentTarget.dataset.child || "该潜客");
      const code = String(event.currentTarget.dataset.code || "");
      if (!passId || this.data.passActionBusy) {
        return;
      }

      wx.showModal({
        title: "确认到店核销",
        content: `确认「${childName}」（核销码 ${code}）已到店体验并核销该《试托体验卡》吗？`,
        confirmText: "确认核销",
        confirmColor: "#146C54",
        success: async (res) => {
          if (!res.confirm) {
            return;
          }
          await getComponentAsyncController(this, "_passActionController").run({
            getContextKey: () => "manager-pass-action",
            onStart: () =>
              this.setData({ passActionBusy: true, passErrorMessage: "", passNoticeMessage: "" }),
            task: () => ApiClient.redeemTrialPass(passId),
            onSuccess: ({ trial_pass }) => {
              this.setData({
                passNoticeMessage: `「${trial_pass.child_nickname}」（${trial_pass.code}）已推进为「已到店核销」。`
              });
              wx.showToast({ title: "到店核销成功", icon: "none" });
              this.loadTrialPasses();
            },
            onError: (error) => {
              this.setData({
                passErrorMessage: formatApiError(error, "确认到店核销失败，请稍后重试")
              });
            },
            onFinally: () => this.setData({ passActionBusy: false })
          });
        }
      });
    },

    onOpenConvertModal(event: WechatMiniprogram.BaseEvent) {
      const passId = Number(event.currentTarget.dataset.id || 0);
      const target = this.data.trialPasses.find((p) => p.id === passId);
      if (!target) {
        return;
      }
      const hasReferrer = Boolean(target.referrer);
      this.setData({
        convertingPass: target,
        convertExtendDays: hasReferrer ? 7 : 0,
        convertBonusPoints: 0,
        convertRewardNote: "",
        convertErrorMessage: ""
      });
    },

    onCloseConvertModal() {
      if (this.data.passActionBusy) {
        return;
      }
      this.setData({ convertingPass: null, convertErrorMessage: "" });
    },

    onStopPropagation() {
      // Prevent modal content taps from closing the backdrop
    },

    onPickExtendDays(event: WechatMiniprogram.BaseEvent) {
      const days = Number(event.currentTarget.dataset.days ?? 0);
      this.setData({ convertExtendDays: days, convertErrorMessage: "" });
    },

    onCustomExtendDaysInput(event: WechatMiniprogram.Input) {
      const raw = (event.detail.value || "").replace(/\D/g, "");
      const parsed = raw ? Math.min(365, parseInt(raw, 10)) : 0;
      this.setData({ convertExtendDays: parsed, convertErrorMessage: "" });
    },

    onPickBonusPoints(event: WechatMiniprogram.BaseEvent) {
      const pts = Number(event.currentTarget.dataset.points ?? 0);
      this.setData({ convertBonusPoints: pts, convertErrorMessage: "" });
    },

    onCustomBonusPointsInput(event: WechatMiniprogram.Input) {
      const raw = (event.detail.value || "").replace(/\D/g, "");
      const parsed = raw ? Math.min(500, parseInt(raw, 10)) : 0;
      this.setData({ convertBonusPoints: parsed, convertErrorMessage: "" });
    },

    onConvertNoteInput(event: WechatMiniprogram.Input) {
      this.setData({ convertRewardNote: event.detail.value || "", convertErrorMessage: "" });
    },

    async onConfirmConvertPass() {
      const target = this.data.convertingPass;
      if (!target || this.data.passActionBusy) {
        return;
      }
      const hasReferrer = Boolean(target.referrer);
      const extendDays = hasReferrer ? this.data.convertExtendDays : 0;
      const bonusPoints = hasReferrer ? this.data.convertBonusPoints : 0;
      const rewardNote = this.data.convertRewardNote.trim();

      await getComponentAsyncController(this, "_passActionController").run({
        getContextKey: () => "manager-pass-action",
        onStart: () => this.setData({ passActionBusy: true, convertErrorMessage: "" }),
        task: () =>
          ApiClient.convertTrialPass(target.id, {
            reward_extend_days: extendDays,
            reward_habit_points: bonusPoints,
            reward_note: rewardNote || undefined
          }),
        onSuccess: ({ trial_pass }) => {
          this.setData({
            convertingPass: null,
            passNoticeMessage: trial_pass.reward_note
              ? `「${trial_pass.child_nickname}」已确认报名转化：${trial_pass.reward_note}`
              : `「${trial_pass.child_nickname}」已确认报名转化！`
          });
          wx.showToast({ title: "已确认报名转化", icon: "none" });
          this.loadTrialPasses();
        },
        onError: (error) => {
          this.setData({
            convertErrorMessage: formatApiError(error, "确认报名转化失败，请重试")
          });
        },
        onFinally: () => this.setData({ passActionBusy: false })
      });
    },

    onSelectFilter(event: WechatMiniprogram.BaseEvent) {
      const key = String(event.currentTarget.dataset.key || "all") as ReferralFilterKey;
      if (key === this.data.referralFilter) {
        return;
      }
      this.setData({ referralFilter: key });
      this.loadLeads();
    },

    onRefresh() {
      this.loadTrialPasses();
      this.loadLeads();
    },

    onCallLead(event: WechatMiniprogram.BaseEvent) {
      const phone = String(event.currentTarget.dataset.phone || "");
      if (!phone) {
        return;
      }
      wx.makePhoneCall({ phoneNumber: phone });
    },

    onPreviewDiagnosisPhoto(event: WechatMiniprogram.BaseEvent) {
      previewSinglePhoto(String(event.currentTarget.dataset.url || ""));
    }
  }
});
