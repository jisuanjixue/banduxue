import { TrialPassIntent } from "../../modules/guest-flow";

interface PhoneNumberEventDetail {
  code?: string;
  errMsg?: string;
}

// Stateless Trial Pass presentation module: 1 prop (`view`), 1 event (`intent`).
// Retains the native WeChat `<button open-type="getPhoneNumber">` trigger and forwards
// all user intents across the seam to the parent GuestFlow module.
Component({
  properties: {
    view: {
      type: Object
    }
  },

  methods: {
    emitIntent(intent: TrialPassIntent) {
      this.triggerEvent("intent", intent);
    },

    onPickPassGrade(event: WechatMiniprogram.BaseEvent) {
      const grade = Number(event.currentTarget.dataset.grade || 3);
      this.emitIntent({ type: "passGrade", grade });
    },

    onPassNicknameInput(event: WechatMiniprogram.Input) {
      this.emitIntent({
        type: "passField",
        field: "childNickname",
        value: event.detail.value || ""
      });
    },

    onPassSchoolInput(event: WechatMiniprogram.Input) {
      this.emitIntent({
        type: "passField",
        field: "schoolName",
        value: event.detail.value || ""
      });
    },

    onPassCampusChange(event: WechatMiniprogram.PickerChange) {
      this.emitIntent({
        type: "passCampus",
        index: Number(event.detail.value || 0)
      });
    },

    onPassDateChange(event: WechatMiniprogram.PickerChange) {
      this.emitIntent({
        type: "passField",
        field: "plannedVisitDate",
        value: String(event.detail.value || "")
      });
    },

    onToggleExtraClaimForm() {
      this.emitIntent({ type: "passToggleExtraForm" });
    },

    onCopyPassCode(event: WechatMiniprogram.BaseEvent) {
      this.emitIntent({
        type: "passCopyCode",
        code: String(event.currentTarget.dataset.code || "")
      });
    },

    onGetPhoneNumberAndClaim(event: WechatMiniprogram.CustomEvent<PhoneNumberEventDetail>) {
      this.emitIntent({
        type: "passPhoneAuth",
        phoneCode: event.detail?.code
      });
    },

    onClaimTrialPass() {
      this.emitIntent({ type: "passClaim" });
    }
  }
});
