import { BanduxueAppOption } from "../../app";
import { ENV_CONFIG } from "../../config/env";
import { ApiClient, ApiRequestError } from "../../services/api";
import { SessionService } from "../../services/session";
import { OpenPosterEventDetail, ProgressPosterTheme } from "../../types/acquisition";
import { ParentStudentItem } from "../../types/family";
import { SessionPayload, SessionUser, TabItem, UserRoleKey } from "../../types/session";
import { ShareSheetPayload } from "../../types/share";
import { flushPendingToast } from "../../utils/feedback";

const TAB_DESCRIPTIONS: Record<string, string> = {
  dashboard: "管理员督办看板：实时查看今日各晚托组到校签到进度与每日学情日报发送状态。",
  students: "学员续期管理：维护学员在托、已到期、已归档档案与 5 天到期续期提醒。",
  leads: "试托线索管理：查看访客诊断手机号线索与试托体验卡核销转化进度。",
  org: "校区组织管理：维护自家校区、日校班级字典、晚托组与辅导老师手机号白名单。",
  roster: "接校日报工作台：查看负责晚托组今日在托学员、置顶明日叮嘱与 30 秒 AI 日报采集。",
  homework: "班级作业工作台：按日校班级录入或拍照同步共享学校作业清单并记录单科耗时。",
  mistakes: "错题巩固工作台：查看学员个人错题档案并勾选生成 A4 PDF 巩固练习卷。",
  daily: "今日学情：查收学员到离校签到动态、每日学情日报并提交明日叮嘱。",
  growth: "成长积分：查看学员当前习惯积分余额、荣誉勋章墙与周/月书写对比成长报告。",
  family: "家人与邀请：邀请爸爸、爷爷、奶奶共同关注（单学员最多绑定 6 位家长）及多学员切换。"
};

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

  onLoad(options: Record<string, string | undefined>) {
    const tab = (options?.tab || "").trim();
    const studentId = Number(options?.student_id || 0);
    const dateStr = (options?.date || "").trim();
    const referral = SessionService.extractReferralFromQuery(options);

    if (referral) {
      SessionService.captureReferralIfAbsent(referral);
      this.setData({
        guestReferralCode: referral.referral_code || "",
        guestReferralScene: referral.scene || ""
      });
    }

    if (tab || studentId || dateStr) {
      this.setData({
        deepLinkTab: tab,
        deepLinkStudentId: studentId,
        deepLinkDate: dateStr
      });
    }
  },

  onReady() {
    (this as unknown as { _pageReady?: boolean })._pageReady = true;
    flushPendingToast();
  },

  onShow() {
    const app = getApp<BanduxueAppOption>();
    const total = (app?.globalData?.statusBarHeight ?? 20) + (app?.globalData?.navBarHeight ?? 48);
    this.setData({ headerTotalHeight: total });
    if ((this as unknown as { _pageReady?: boolean })._pageReady) {
      flushPendingToast();
    }
    this.bootstrapWorkspace();
  },

  async bootstrapWorkspace() {
    try {
      const fresh = await SessionService.bootstrapAuthenticatedSession(
        (cached) => this.applySession(cached),
        (session) => this.applySession(session),
        { allowGuestLanding: true }
      );
      if (!fresh) {
        this.setData({
          user: null,
          activeRole: "guest",
          headerTitle: "伴读学 · 访客体验",
          roleLabel: "访客体验",
          canSwitchRoles: false,
          tabs: [],
          activeTab: "",
          parentStudents: [],
          selectedParentStudentId: 0,
          guestRefreshNonce: this.data.guestRefreshNonce + 1,
          workspaceError: ""
        });
        return;
      }

      if (fresh.user.active_role === "manager") {
        this.setData({
          managerRefreshNonce: this.data.managerRefreshNonce + 1,
          parentStudents: [],
          selectedParentStudentId: 0
        });
      } else if (fresh.user.active_role === "tutor") {
        this.setData({
          tutorRefreshNonce: this.data.tutorRefreshNonce + 1,
          parentStudents: [],
          selectedParentStudentId: 0
        });
      } else if (fresh.user.active_role === "parent") {
        const { students } = await ApiClient.fetchParentStudents();
        const preferredId = this.data.deepLinkStudentId || this.data.selectedParentStudentId;
        const selected = students.find((s) => s.id === preferredId) || students[0] || null;
        this.setData({
          parentStudents: students,
          selectedParentStudentId: selected ? selected.id : 0,
          deepLinkStudentId: 0,
          parentRefreshNonce: this.data.parentRefreshNonce + 1
        });
      } else {
        this.setData({
          parentStudents: [],
          selectedParentStudentId: 0,
          guestRefreshNonce: this.data.guestRefreshNonce + 1
        });
      }
      this.setData({ workspaceError: "" });
    } catch (error) {
      if (error instanceof ApiRequestError) {
        this.setData({ workspaceError: error.message });
      }
    }
  },

  applySession(session: SessionPayload) {
    const role = session.user.active_role;
    const nav = session.workspace_navigation;
    const tabs = nav.tabs || [];
    const deepLinkValid =
      this.data.deepLinkTab && tabs.some((t) => t.key === this.data.deepLinkTab);
    const currentTabValid = tabs.some((t) => t.key === this.data.activeTab);
    const nextTab = deepLinkValid
      ? this.data.deepLinkTab
      : currentTabValid
        ? this.data.activeTab
        : nav.default_tab;
    const activeTabItem = tabs.find((t) => t.key === nextTab);
    const headerTitle = nav.header_title || nav.pill_label || "伴读学";

    this.setData({
      user: session.user,
      activeRole: role,
      headerTitle,
      roleLabel: nav.pill_label,
      canSwitchRoles: session.user.can_switch_roles,
      tabs,
      activeTab: nextTab,
      deepLinkTab: deepLinkValid ? "" : this.data.deepLinkTab,
      activeTabLabel: activeTabItem ? activeTabItem.label : headerTitle,
      activeTabDescription: TAB_DESCRIPTIONS[nextTab] || ""
    });
  },

  onTabChange(event: WechatMiniprogram.CustomEvent<{ key: string }>) {
    const key = event.detail?.key;
    if (!key) {
      return;
    }

    // Tutor's 4th tab ("切换视角") opens the role switcher in a single tap.
    if (key === "profile") {
      this.onOpenRoleSwitch();
      return;
    }

    const tabItem = this.data.tabs.find((t) => t.key === key);
    this.setData({
      activeTab: key,
      activeTabLabel: tabItem ? tabItem.label : this.data.headerTitle,
      activeTabDescription: TAB_DESCRIPTIONS[key] || ""
    });
  },

  onOpenRoleSwitch() {
    wx.navigateTo({ url: "/pages/role-switch/index" });
  },

  onSelectParentStudent(event: WechatMiniprogram.CustomEvent<{ studentId: number }>) {
    const id = Number(event.detail?.studentId || 0);
    if (!id) {
      return;
    }
    this.setData({ selectedParentStudentId: id });
  },

  onOpenShareSheet(event: WechatMiniprogram.CustomEvent<{ payload: ShareSheetPayload }>) {
    const payload = event.detail?.payload;
    if (!payload) {
      return;
    }
    this.setData({ activeShareSheet: payload });
  },

  onCloseShareSheet() {
    this.setData({ activeShareSheet: null });
  },

  onOpenPosterModal(event: WechatMiniprogram.CustomEvent<OpenPosterEventDetail>) {
    if (!this.data.selectedParentStudentId) {
      return;
    }
    const detail = event.detail || {};
    this.setData({
      posterModalVisible: true,
      posterModalTheme: detail.theme || "growth_report",
      posterDailyReportId: Number(detail.dailyReportId || 0),
      posterGrowthReportId: Number(detail.growthReportId || 0),
      posterStudentBadgeId: Number(detail.studentBadgeId || 0)
    });
  },

  onClosePosterModal() {
    this.setData({ posterModalVisible: false });
  },

  onDevPreviewShareTarget() {
    const path = this.data.activeShareSheet?.devPreviewPath;
    if (!path) {
      return;
    }
    this.setData({ activeShareSheet: null });
    wx.navigateTo({ url: path });
  },

  onShareAppMessage(): WechatMiniprogram.Page.ICustomShareContent {
    const sheet = this.data.activeShareSheet;
    if (sheet) {
      return {
        title: sheet.cardTitle,
        path: sheet.sharePath,
        imageUrl: sheet.imageUrl
      };
    }
    return {
      title: "伴读学 · 小学生晚托家校与成长档案",
      path: "/pages/workspace/index"
    };
  }
});
