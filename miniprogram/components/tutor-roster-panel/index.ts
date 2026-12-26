// Thin WeChat Mini Program presentation adapter for Tutor Roster ("接校日报").
// Delegates all state transitions, RequestGuard lifecycle, and mutations to TutorRosterFlow.

import { mountWechatTutorRosterFlow } from "../../adapters/tutor-roster-wechat";
import { TutorRosterFlow } from "../../modules/tutor-roster-flow";

interface FlowHolder {
  _flow?: TutorRosterFlow | null;
}

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {},

  lifetimes: {
    attached() {
      this.ensureFlow().loadRoster();
    },
    detached() {
      const holder = this as unknown as FlowHolder;
      holder._flow?.dispose();
      holder._flow = null;
    }
  },

  observers: {
    refreshNonce(val: number) {
      if (val > 0) {
        this.ensureFlow().reloadCurrentGroup();
      }
    }
  },

  methods: {
    ensureFlow(): TutorRosterFlow {
      const holder = this as unknown as FlowHolder;
      if (!holder._flow) {
        holder._flow = mountWechatTutorRosterFlow(this);
      }
      return holder._flow;
    },

    onCareGroupChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.ensureFlow().selectCareGroupByIndex(Number(event.detail?.value || 0));
    },

    onSelectStatusFilter(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().toggleStatusFilter(String(event.currentTarget.dataset.status || ""));
    },

    onResetStatusFilter() {
      this.ensureFlow().resetStatusFilter();
    },

    onToggleMultiSelectMode() {
      this.ensureFlow().toggleMultiSelectMode();
    },

    onToggleSelectStudent(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().toggleSelectStudent(Number(event.currentTarget.dataset.id || 0));
    },

    onSingleCheckIn(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().singleCheckIn(Number(event.currentTarget.dataset.id || 0));
    },

    onSingleCheckOut(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().singleCheckOut(Number(event.currentTarget.dataset.id || 0));
    },

    onBatchCheckInAllPending() {
      this.ensureFlow().batchCheckInAllPending();
    },

    onBatchSelectedCheckIn() {
      this.ensureFlow().batchSelectedCheckIn();
    },

    onBatchSelectedCheckOut() {
      this.ensureFlow().batchSelectedCheckOut();
    },

    onShareAttendanceCard(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().shareAttendanceCard(Number(event.currentTarget.dataset.id || 0));
    },

    onInvitePrimaryParent(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().invitePrimaryParent(Number(event.currentTarget.dataset.id || 0));
    },

    onOpenMoreSheet(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().openMoreSheet(Number(event.currentTarget.dataset.id || 0));
    },

    onCloseMoreSheet() {
      this.ensureFlow().closeMoreSheet();
    },

    onTapMoreAction(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().tapMoreAction(String(event.currentTarget.dataset.action || ""));
    },

    onRefreshRoster() {
      this.ensureFlow().refreshRoster();
    },

    onOpenReportDrawer(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().openReportDrawer(Number(event.currentTarget.dataset.id || 0));
    },

    onCloseReportDrawer() {
      this.ensureFlow().closeReportDrawer();
    },

    onReportDrawerUpdated() {
      this.ensureFlow().reloadCurrentGroup();
    },

    onOpenRedeemModal(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().openRedeemModal(
        Number(event.currentTarget.dataset.id || 0),
        String(event.currentTarget.dataset.name || "")
      );
    },

    onCloseRedeemModal() {
      this.ensureFlow().closeRedeemModal();
    },

    onRedeemedPoints() {
      this.ensureFlow().reloadCurrentGroup();
    },

    onOpenGrowthDrawer(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().openGrowthDrawer(
        Number(event.currentTarget.dataset.id || 0),
        String(event.currentTarget.dataset.name || "")
      );
    },

    onCloseGrowthDrawer() {
      this.ensureFlow().closeGrowthDrawer();
    },

    onGrowthDrawerUpdated() {
      this.ensureFlow().reloadCurrentGroup();
    },

    onOpenProfileDrawer(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().openProfileDrawer(
        Number(event.currentTarget.dataset.id || 0),
        String(event.currentTarget.dataset.name || "")
      );
    },

    onCloseProfileDrawer() {
      this.ensureFlow().closeProfileDrawer();
    },

    onProfileDrawerUpdated() {
      this.ensureFlow().reloadCurrentGroup();
    },

    onForwardShareSheet(event: WechatMiniprogram.CustomEvent) {
      this.triggerEvent("openshare", event.detail);
    },

    onAcknowledgePinnedNote(event: WechatMiniprogram.CustomEvent<{ reportId: number }>) {
      this.ensureFlow().acknowledgePinnedNote(Number(event.detail?.reportId || 0));
    }
  }
});
