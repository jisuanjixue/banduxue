import { ApiClient } from "../../services/api";
import {
  GuestTrialPassItem,
  OpenCampusOption,
  ReferralAttributionInput
} from "../../types/acquisition";
import { buildCode39SvgDataUri } from "../../utils/barcode";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

const GRADE_OPTIONS = [1, 2, 3, 4, 5, 6];

interface GuestTrialPassViewItem extends GuestTrialPassItem {
  barcode_uri: string;
}

interface PhoneNumberEventDetail {
  code?: string;
  errMsg?: string;
}

function decorateTrialPasses(passes: GuestTrialPassItem[]): GuestTrialPassViewItem[] {
  return passes.map((p) => ({
    ...p,
    barcode_uri: buildCode39SvgDataUri(p.code)
  }));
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
    authenticated: {
      type: Boolean,
      value: false
    },
    authorizing: {
      type: Boolean,
      value: false
    },
    referrer: {
      type: Object
    },
    campuses: {
      type: Array,
      value: [] as OpenCampusOption[]
    },
    defaultCampusId: {
      type: Number,
      value: 0
    },
    trialPasses: {
      type: Array,
      value: [] as GuestTrialPassItem[]
    },
    highlighted: {
      type: Boolean,
      value: false
    },
    preferredGrade: {
      type: Number,
      value: 3
    },
    referralInput: {
      type: Object
    },
    autoClaimNonce: {
      type: Number,
      value: 0
    },
    externalErrorMessage: {
      type: String,
      value: ""
    },
    externalNoticeMessage: {
      type: String,
      value: ""
    }
  },

  data: {
    gradeOptions: GRADE_OPTIONS,
    campusNames: [] as string[],
    selectedCampusIndex: 0,
    selectedCampusId: 0,
    viewPasses: [] as GuestTrialPassViewItem[],
    showClaimFormWhenHasPass: false,
    passChildNickname: "",
    passSchoolName: "",
    passGrade: 3,
    plannedVisitDate: "",
    minVisitDate: "",
    maxVisitDate: "",
    claimingPass: false,
    passErrorMessage: "",
    passNoticeMessage: ""
  },

  lifetimes: {
    attached() {
      (this as unknown as { _lastAutoClaimNonce: number })._lastAutoClaimNonce =
        this.properties.autoClaimNonce || 0;
      this.setData({
        plannedVisitDate: formatLocalIsoDate(1),
        minVisitDate: formatLocalIsoDate(0),
        maxVisitDate: formatLocalIsoDate(60),
        passGrade: this.properties.preferredGrade || 3
      });
      this.syncCampuses(
        (this.properties.campuses || []) as OpenCampusOption[],
        this.properties.defaultCampusId
      );
      this.setData({
        viewPasses: decorateTrialPasses((this.properties.trialPasses || []) as GuestTrialPassItem[])
      });
    },
    detached() {
      getComponentAsyncController(this).dispose();
    }
  },

  observers: {
    "campuses, defaultCampusId"(campuses: OpenCampusOption[], defaultCampusId: number) {
      this.syncCampuses(campuses || [], defaultCampusId || 0);
    },
    trialPasses(passes: GuestTrialPassItem[]) {
      this.setData({
        viewPasses: decorateTrialPasses(passes || [])
      });
    },
    preferredGrade(grade: number) {
      if (grade >= 1 && grade <= 6 && grade !== this.data.passGrade) {
        this.setData({ passGrade: grade });
      }
    },
    externalErrorMessage(msg: string) {
      if (msg) {
        this.setData({ passErrorMessage: msg, passNoticeMessage: "" });
      }
    },
    externalNoticeMessage(msg: string) {
      if (msg) {
        this.setData({ passNoticeMessage: msg, passErrorMessage: "" });
      }
    },
    autoClaimNonce(nonce: number) {
      const host = this as unknown as { _lastAutoClaimNonce: number };
      if (nonce <= 0 || nonce === host._lastAutoClaimNonce || !this.properties.authenticated) {
        return;
      }
      host._lastAutoClaimNonce = nonce;
      if (this.hasFilledClaimForm()) {
        this.onClaimTrialPass();
      } else {
        this.setData({
          passErrorMessage: "",
          passNoticeMessage: "手机号授权成功！请补充孩子小名与就读小学后点击下方按钮立即领卡。"
        });
        this.triggerEvent("claimingchange", { claiming: false });
      }
    }
  },

  methods: {
    hasFilledClaimForm(): boolean {
      return (
        this.data.passChildNickname.trim().length > 0 &&
        this.data.passSchoolName.trim().length > 0 &&
        this.data.selectedCampusId > 0
      );
    },
    syncCampuses(campuses: OpenCampusOption[], defaultCampusId: number) {
      const campusNames = campuses.map((c) => c.name);
      const preferredId =
        this.data.selectedCampusId && campuses.some((c) => c.id === this.data.selectedCampusId)
          ? this.data.selectedCampusId
          : defaultCampusId || (campuses[0] ? campuses[0].id : 0);
      const campusIdx = Math.max(
        0,
        campuses.findIndex((c) => c.id === preferredId)
      );
      this.setData({
        campusNames,
        selectedCampusIndex: campusIdx,
        selectedCampusId: campuses[campusIdx] ? campuses[campusIdx].id : 0
      });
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
      const campuses = (this.properties.campuses || []) as OpenCampusOption[];
      const campus = campuses[idx];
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

    onGetPhoneNumberAndClaim(event: WechatMiniprogram.CustomEvent<PhoneNumberEventDetail>) {
      const phoneCode = event.detail?.code;
      if (!phoneCode) {
        this.setData({
          passErrorMessage: "您取消了手机号授权，授权后即可立即领取电子《试托体验卡》"
        });
        return;
      }
      this.setData({ passErrorMessage: "", passNoticeMessage: "" });
      this.triggerEvent("phoneauth", {
        phoneCode,
        hasFilledForm: this.hasFilledClaimForm()
      });
    },

    async onClaimTrialPass() {
      if (!this.properties.authenticated) {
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

      const referral = (this.properties.referralInput || null) as ReferralAttributionInput | null;
      await getComponentAsyncController(this).run({
        getContextKey: () => `guest-trial-pass:${campusId}`,
        onStart: () => {
          this.setData({ claimingPass: true, passErrorMessage: "", passNoticeMessage: "" });
          this.triggerEvent("claimingchange", { claiming: true });
        },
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
          const nextRawPasses = [
            trial_pass,
            ...((this.properties.trialPasses || []) as GuestTrialPassItem[]).filter(
              (p) => p.id !== trial_pass.id
            )
          ];
          this.setData({
            viewPasses: decorateTrialPasses(nextRawPasses),
            showClaimFormWhenHasPass: false,
            passChildNickname: "",
            passNoticeMessage: `电子《试托体验卡》领取成功！核销码 ${trial_pass.code}，已实时同步校区店长。`
          });
          wx.showToast({ title: "《试托体验卡》领取成功", icon: "none" });
          this.triggerEvent("claimed", {
            trialPass: trial_pass,
            referrer: lead.referrer || null
          });
        },
        onError: (error) => {
          this.setData({
            passErrorMessage: formatApiError(error, "领取《试托体验卡》失败，请检查填写信息后重试")
          });
        },
        onFinally: () => {
          this.setData({ claimingPass: false });
          this.triggerEvent("claimingchange", { claiming: false });
        }
      });
    }
  }
});
