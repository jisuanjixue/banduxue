// Thin WeChat Mini Program page shell for Variant A Workspace (pages/workspace/index).
// All bootstrap concurrency protection, deep-link tab consumption, and overlay state live in
// WorkspaceFlow (modules/workspace-flow.ts) wired via mountWechatWorkspaceFlow.

import { BanduxueAppOption } from "../../app";
import { mountWechatWorkspaceFlow } from "../../adapters/workspace-wechat";
import { ENV_CONFIG } from "../../config/env";
import { WorkspaceFlow } from "../../modules/workspace-flow";
import { OpenPosterEventDetail, ProgressPosterTheme } from "../../types/acquisition";
import { ParentStudentItem } from "../../types/family";
import { SessionUser, TabItem, UserRoleKey } from "../../types/session";
import { ShareSheetPayload } from "../../types/share";
import { flushPendingToast } from "../../utils/feedback";

interface WorkspacePageInternals {
  _flow?: WorkspaceFlow | null;
  _pageReady?: boolean;
}

Page({
  data: {
    user: null as SessionUser | null,
    activeRole: "guest" as UserRoleKey,
    headerTitle: "伴读学",
    roleLabel: "访客体验",
    canSwitchRoles: false,
    tabs: [] as TabItem[],
    activeTab: "",
    activeTabLabel: "",
    activeTabDescription: "",
    parentStudents: [] as ParentStudentItem[],
    selectedParentStudentId: 0,
    deepLinkTab: "",
    deepLinkStudentId: 0,
    deepLinkDate: "",
    guestReferralCode: "",
    guestReferralScene: "",
    guestRefreshNonce: 0,
    managerRefreshNonce: 0,
    tutorRefreshNonce: 0,
    parentRefreshNonce: 0,
    headerTotalHeight: 68,
    activeShareSheet: null as ShareSheetPayload | null,
    posterModalVisible: false,
    posterModalTheme: "growth_report" as ProgressPosterTheme,
    posterDailyReportId: 0,
    posterGrowthReportId: 0,
    posterStudentBadgeId: 0,
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin,
    workspaceError: ""
  },

  ensureFlow(): WorkspaceFlow {
    const internals = this as unknown as WorkspacePageInternals;
    if (!internals._flow) {
      internals._flow = mountWechatWorkspaceFlow(this);
    }
    return internals._flow;
  },

  onLoad(options: Record<string, string | undefined>) {
    this.ensureFlow().applyLaunchQuery(options);
  },

  onReady() {
    (this as unknown as WorkspacePageInternals)._pageReady = true;
    flushPendingToast();
  },

  onShow() {
    const app = getApp<BanduxueAppOption>();
    const total = Math.round(
      (app?.globalData?.statusBarHeight ?? 20) + (app?.globalData?.navBarHeight ?? 48)
    );
    const flow = this.ensureFlow();
    flow.setHeaderTotalHeight(total);

    if ((this as unknown as WorkspacePageInternals)._pageReady) {
      flushPendingToast();
    }
    void this.bootstrapWorkspace();
  },

  onUnload() {
    const internals = this as unknown as WorkspacePageInternals;
    internals._flow?.dispose();
    internals._flow = null;
  },

  // Retained as a top-level Page method because WXML binds `bind:sessionchanged="bootstrapWorkspace"`.
  bootstrapWorkspace() {
    return this.ensureFlow().bootstrap();
  },

  onTabChange(event: WechatMiniprogram.CustomEvent<{ key: string }>) {
    this.ensureFlow().selectTab(event.detail?.key || "");
  },

  onOpenRoleSwitch() {
    this.ensureFlow().openRoleSwitch();
  },

  onSelectParentStudent(event: WechatMiniprogram.CustomEvent<{ studentId: number }>) {
    this.ensureFlow().selectParentStudent(Number(event.detail?.studentId || 0));
  },

  onOpenShareSheet(event: WechatMiniprogram.CustomEvent<{ payload: ShareSheetPayload }>) {
    if (event.detail?.payload) {
      this.ensureFlow().openShareSheet(event.detail.payload);
    }
  },

  onCloseShareSheet() {
    this.ensureFlow().closeShareSheet();
  },

  onOpenPosterModal(event: WechatMiniprogram.CustomEvent<OpenPosterEventDetail>) {
    this.ensureFlow().openPosterModal(event.detail);
  },

  onClosePosterModal() {
    this.ensureFlow().closePosterModal();
  },

  onDevPreviewShareTarget() {
    this.ensureFlow().previewDevShareTarget();
  },

  onShareAppMessage(): WechatMiniprogram.Page.ICustomShareContent {
    return this.ensureFlow().buildShareAppMessage();
  }
});
