import { ENV_CONFIG } from "../../config/env";
import { ApiClient, ApiRequestError } from "../../services/api";
import { loadAuthenticatedSession } from "../../services/session-loader";
import { ParentInvitationIssued, ParentStudentItem } from "../../types/family";
import { TutorOrganizationCampus } from "../../types/organization";
import { SessionPayload, SessionUser, TabItem, UserRoleKey } from "../../types/session";
import { StudentItem } from "../../types/student";
import { getRoleDisplayTitle } from "../../utils/navigation";

const TAB_DESCRIPTIONS: Record<string, string> = {
  dashboard: "店长督办看板：实时查看今日各晚托组到校签到进度与每日学情日报发送状态。",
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
    tutorCampuses: [] as TutorOrganizationCampus[],
    tutorStudents: [] as StudentItem[],
    tutorExpiringStudents: [] as StudentItem[],
    parentStudents: [] as ParentStudentItem[],
    selectedParentStudentId: 0,
    selectedParentStudent: null as ParentStudentItem | null,
    activeShareInvitation: null as ParentInvitationIssued | null,
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin,
    workspaceError: ""
  },

  onShow() {
    this.bootstrapWorkspace();
  },

  async bootstrapWorkspace() {
    try {
      const fresh = await loadAuthenticatedSession(
        (cached) => this.applySession(cached),
        (session) => this.applySession(session)
      );
      if (!fresh) {
        return;
      }

      await ApiClient.fetchWorkspace(fresh.user.active_role);
      if (fresh.user.active_role === "tutor") {
        const [tutorOrg, tutorStudentsRes] = await Promise.all([
          ApiClient.fetchTutorOrganization(),
          ApiClient.fetchTutorStudents()
        ]);
        this.setData({
          tutorCampuses: tutorOrg.campuses,
          tutorStudents: tutorStudentsRes.students,
          tutorExpiringStudents: tutorStudentsRes.expiring_soon_students,
          parentStudents: [],
          selectedParentStudentId: 0,
          selectedParentStudent: null
        });
      } else if (fresh.user.active_role === "parent") {
        const { students } = await ApiClient.fetchParentStudents();
        const selected =
          students.find((s) => s.id === this.data.selectedParentStudentId) || students[0] || null;
        this.setData({
          parentStudents: students,
          selectedParentStudentId: selected ? selected.id : 0,
          selectedParentStudent: selected,
          tutorCampuses: [],
          tutorStudents: [],
          tutorExpiringStudents: []
        });
      } else {
        this.setData({
          tutorCampuses: [],
          tutorStudents: [],
          tutorExpiringStudents: [],
          parentStudents: [],
          selectedParentStudentId: 0,
          selectedParentStudent: null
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
    const found = this.data.parentStudents.find((s) => s.id === id) || null;
    if (!found) {
      return;
    }
    this.setData({
      selectedParentStudentId: found.id,
      selectedParentStudent: found
    });
  },

  async onTutorInvitePrimaryParent(event: WechatMiniprogram.TouchEvent) {
    const studentId = Number(event.currentTarget.dataset.id || 0);
    if (!studentId) {
      return;
    }
    try {
      const { invitation } = await ApiClient.issuePrimaryParentInvitation(studentId);
      this.setData({ activeShareInvitation: invitation, workspaceError: "" });
    } catch (error) {
      const message =
        error instanceof ApiRequestError ? error.message : "生成邀请卡片失败，请稍后重试";
      this.setData({ workspaceError: message });
    }
  },

  onOpenShareInviteSheet(
    event: WechatMiniprogram.CustomEvent<{ invitation: ParentInvitationIssued }>
  ) {
    const invitation = event.detail?.invitation;
    if (!invitation) {
      return;
    }
    this.setData({ activeShareInvitation: invitation });
  },

  onCloseShareSheet() {
    this.setData({ activeShareInvitation: null });
  },

  onStopPropagation() {
    // Prevent modal content taps from closing the backdrop
  },

  onDevPreviewInvitePage() {
    const invite = this.data.activeShareInvitation;
    if (!invite) {
      return;
    }
    this.setData({ activeShareInvitation: null });
    wx.navigateTo({ url: invite.share_path });
  },

  onShareAppMessage(): WechatMiniprogram.Page.ICustomShareContent {
    const invite = this.data.activeShareInvitation;
    if (invite) {
      return {
        title: invite.share_title,
        path: invite.share_path
      };
    }
    return {
      title: "伴读学 · 小学生晚托家校与成长档案",
      path: "/pages/workspace/index"
    };
  }
});
