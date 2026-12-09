import { ApiClient, ApiRequestError } from "../../services/api";
import { AuthStore } from "../../services/auth-store";
import { SessionPayload, SessionUser, TabItem, UserRoleKey } from "../../types/session";
import { getRoleDisplayTitle, VARIANT_A_NAVIGATION } from "../../utils/navigation";

const TAB_DESCRIPTIONS: Record<string, string> = {
  dashboard: "店长督办看板：实时查看今日各晚托组到校签到进度与每日学情日报发送状态。",
  students: "学员续期管理：维护学员在托、已到期、已归档档案与 5 天到期续费预警。",
  leads: "试托线索管理：查看访客诊断手机号线索与试托体验卡核销转化进度。",
  org: "校区组织管理：维护自家校区、日校班级字典、晚托组与辅导老师手机号白名单。",
  roster: "接校日报工作台：查看负责晚托组今日在托学员、置顶明日叮嘱与 30 秒 AI 日报采集。",
  homework: "班级作业工作台：按日校班级录入或拍照同步共享学校作业清单并记录单科耗时。",
  mistakes: "错题巩固工作台：查看学员个人错题档案并勾选生成 A4 PDF 巩固练习卷。",
  daily: "今日学情：查收孩子到离校签到动态、每日学情日报并提交明日叮嘱。",
  growth: "成长积分：查看孩子当前习惯积分余额、荣誉勋章墙与周/月书写对比成长报告。",
  family: "家人与邀请：邀请爸爸、爷爷、奶奶共同关注（单学员最多绑定 6 位家长）及多孩切换。"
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
    workspaceError: ""
  },

  onShow() {
    this.bootstrapWorkspace();
  },

  async bootstrapWorkspace() {
    const cached = AuthStore.getSession();
    if (!cached) {
      wx.reLaunch({ url: "/pages/login/index" });
      return;
    }

    this.applySession(cached);

    try {
      const fresh = await ApiClient.fetchSession();
      AuthStore.saveSession(fresh);
      this.applySession(fresh);

      await ApiClient.fetchWorkspace(fresh.user.active_role);
      this.setData({ workspaceError: "" });
    } catch (error) {
      if (error instanceof ApiRequestError && error.statusCode === 401) {
        wx.reLaunch({ url: "/pages/login/index" });
        return;
      }
      if (error instanceof ApiRequestError) {
        this.setData({ workspaceError: error.message });
      }
    }
  },

  applySession(session: SessionPayload) {
    const role = session.user.active_role;
    const nav = session.workspace_navigation || VARIANT_A_NAVIGATION[role];
    const tabs = nav.tabs || [];
    const currentTabValid = tabs.some((t) => t.key === this.data.activeTab);
    const nextTab = currentTabValid ? this.data.activeTab : nav.default_tab;
    const activeTabItem = tabs.find((t) => t.key === nextTab);

    this.setData({
      user: session.user,
      activeRole: role,
      headerTitle: getRoleDisplayTitle(role),
      roleLabel: nav.pill_label,
      canSwitchRoles: session.user.can_switch_roles,
      tabs,
      activeTab: nextTab,
      activeTabLabel: activeTabItem ? activeTabItem.label : getRoleDisplayTitle(role),
      activeTabDescription: TAB_DESCRIPTIONS[nextTab] || ""
    });
  },

  onTabChange(event: WechatMiniprogram.CustomEvent<{ key: string }>) {
    const key = event.detail?.key;
    if (!key) {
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
  }
});
