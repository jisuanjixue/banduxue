// Deep headless module for the Variant A multi-role Workspace page (pages/workspace/index).
// Prevents concurrent onShow() bootstrap races via RequestGuard, preserves deep-link tabs
// until fresh session verification completes, and isolates share-sheet / poster-modal state.

import { ApiRequestError } from "../services/http";
import { OpenPosterEventDetail, ProgressPosterTheme } from "../types/acquisition";
import { ParentStudentItem } from "../types/family";
import { SessionPayload, SessionUser, TabItem, UserRoleKey } from "../types/session";
import { ShareSheetPayload } from "../types/share";
import { RequestGuard } from "../utils/request-guard";
import { ClientSession } from "./client-session";

export const WORKSPACE_TAB_DESCRIPTIONS: Record<string, string> = {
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

// 1:1 view projection for pages/workspace/index.wxml bindings.
export interface WorkspaceViewState {
  user: SessionUser | null;
  activeRole: UserRoleKey;
  headerTitle: string;
  roleLabel: string;
  canSwitchRoles: boolean;
  tabs: TabItem[];
  activeTab: string;
  activeTabLabel: string;
  activeTabDescription: string;
  parentStudents: ParentStudentItem[];
  selectedParentStudentId: number;
  deepLinkTab: string;
  deepLinkStudentId: number;
  deepLinkDate: string;
  guestReferralCode: string;
  guestReferralScene: string;
  guestRefreshNonce: number;
  managerRefreshNonce: number;
  tutorRefreshNonce: number;
  parentRefreshNonce: number;
  headerTotalHeight: number;
  activeShareSheet: ShareSheetPayload | null;
  posterModalVisible: boolean;
  posterModalTheme: ProgressPosterTheme;
  posterDailyReportId: number;
  posterGrowthReportId: number;
  posterStudentBadgeId: number;
  enableDevMockLogin: boolean;
  workspaceError: string;
}

export type WorkspaceSessionPort = Pick<
  ClientSession,
  "captureReferralFromQuery" | "bootstrapAuthenticatedSession"
>;

export interface WorkspaceBackendPort {
  fetchParentStudents(): Promise<{ students: ParentStudentItem[] }>;
}

export interface WorkspaceHost {
  render(patch: Partial<WorkspaceViewState>): void;
  navigateTo(url: string): void;
}

export interface WorkspaceFlowOptions {
  enableDevMockLogin?: boolean;
}

export interface WorkspaceShareMessage {
  title: string;
  path: string;
  imageUrl?: string;
}

export interface WorkspaceFlow {
  getState(): Readonly<WorkspaceViewState>;
  applyLaunchQuery(query?: Record<string, string | undefined> | null): void;
  setHeaderTotalHeight(height: number): void;
  bootstrap(): Promise<void>;
  selectTab(key: string): void;
  openRoleSwitch(): void;
  selectParentStudent(studentId: number): void;
  openShareSheet(payload: ShareSheetPayload): void;
  closeShareSheet(): void;
  openPosterModal(detail?: OpenPosterEventDetail | null): void;
  closePosterModal(): void;
  previewDevShareTarget(): void;
  buildShareAppMessage(): WorkspaceShareMessage;
  dispose(): void;
}

const VIEW_STATE_KEYS: ReadonlyArray<keyof WorkspaceViewState> = [
  "user",
  "activeRole",
  "headerTitle",
  "roleLabel",
  "canSwitchRoles",
  "tabs",
  "activeTab",
  "activeTabLabel",
  "activeTabDescription",
  "parentStudents",
  "selectedParentStudentId",
  "deepLinkTab",
  "deepLinkStudentId",
  "deepLinkDate",
  "guestReferralCode",
  "guestReferralScene",
  "guestRefreshNonce",
  "managerRefreshNonce",
  "tutorRefreshNonce",
  "parentRefreshNonce",
  "headerTotalHeight",
  "activeShareSheet",
  "posterModalVisible",
  "posterModalTheme",
  "posterDailyReportId",
  "posterGrowthReportId",
  "posterStudentBadgeId",
  "enableDevMockLogin",
  "workspaceError"
];

function createInitialState(enableDevMockLogin: boolean): WorkspaceViewState {
  return {
    user: null,
    activeRole: "guest",
    headerTitle: "伴读学",
    roleLabel: "访客体验",
    canSwitchRoles: false,
    tabs: [],
    activeTab: "",
    activeTabLabel: "",
    activeTabDescription: "",
    parentStudents: [],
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
    activeShareSheet: null,
    posterModalVisible: false,
    posterModalTheme: "growth_report",
    posterDailyReportId: 0,
    posterGrowthReportId: 0,
    posterStudentBadgeId: 0,
    enableDevMockLogin,
    workspaceError: ""
  };
}

function diffView(
  prev: WorkspaceViewState,
  next: WorkspaceViewState
): Partial<WorkspaceViewState> {
  const patch: Partial<WorkspaceViewState> = {};
  for (const key of VIEW_STATE_KEYS) {
    if (!Object.is(prev[key], next[key])) {
      (patch as Record<string, unknown>)[key] = next[key];
    }
  }
  return patch;
}

function projectSessionIntoState(
  state: WorkspaceViewState,
  session: SessionPayload,
  options: { consumeDeepLink: boolean }
): WorkspaceViewState {
  const role = session.user.active_role;
  const nav = session.workspace_navigation;
  const tabs = nav.tabs || [];
  const deepLinkValid = Boolean(state.deepLinkTab && tabs.some((t) => t.key === state.deepLinkTab));
  const currentTabValid = tabs.some((t) => t.key === state.activeTab);
  const nextTab = deepLinkValid
    ? state.deepLinkTab
    : currentTabValid
      ? state.activeTab
      : nav.default_tab;
  const activeTabItem = tabs.find((t) => t.key === nextTab);
  const headerTitle = nav.header_title || nav.pill_label || "伴读学";

  return {
    ...state,
    user: session.user,
    activeRole: role,
    headerTitle,
    roleLabel: nav.pill_label,
    canSwitchRoles: session.user.can_switch_roles,
    tabs,
    activeTab: nextTab,
    // Only consume `deepLinkTab` once the fresh server session confirms the active role/tabs.
    deepLinkTab: options.consumeDeepLink && deepLinkValid ? "" : state.deepLinkTab,
    activeTabLabel: activeTabItem ? activeTabItem.label : headerTitle,
    activeTabDescription: WORKSPACE_TAB_DESCRIPTIONS[nextTab] || ""
  };
}

export function createWorkspaceFlow(
  ports: {
    session: WorkspaceSessionPort;
    backend: WorkspaceBackendPort;
  },
  host: WorkspaceHost,
  options?: WorkspaceFlowOptions
): WorkspaceFlow {
  const bootstrapGuard = new RequestGuard();
  let disposed = false;
  let state = createInitialState(Boolean(options?.enableDevMockLogin));

  function commit(nextState: WorkspaceViewState): void {
    const patch = diffView(state, nextState);
    state = nextState;
    if (!disposed && Object.keys(patch).length > 0) {
      host.render(patch);
    }
  }

  function applyLaunchQuery(query?: Record<string, string | undefined> | null): void {
    if (disposed || !query) {
      return;
    }
    const tab = (query.tab || "").trim();
    const studentId = Number(query.student_id || 0);
    const dateStr = (query.date || "").trim();
    const referral = ports.session.captureReferralFromQuery(query);

    let next = state;
    if (referral) {
      next = {
        ...next,
        guestReferralCode: referral.referral_code || "",
        guestReferralScene: referral.scene || ""
      };
    }
    if (tab || studentId || dateStr) {
      next = {
        ...next,
        deepLinkTab: tab,
        deepLinkStudentId: studentId,
        deepLinkDate: dateStr
      };
    }
    commit(next);
  }

  function setHeaderTotalHeight(height: number): void {
    if (disposed || !Number.isFinite(height)) {
      return;
    }
    commit({ ...state, headerTotalHeight: Math.round(height) });
  }

  // Guarded cached-then-fresh workspace bootstrap: stale onShow() calls are dropped
  // cleanly so rapid foreground transitions never clobber newer role or student state.
  async function bootstrap(): Promise<void> {
    if (disposed) {
      return;
    }
    const token = bootstrapGuard.next();

    try {
      const fresh = await ports.session.bootstrapAuthenticatedSession(
        (cached) => {
          if (!disposed && bootstrapGuard.isCurrent(token)) {
            commit(projectSessionIntoState(state, cached, { consumeDeepLink: false }));
          }
        },
        (session) => {
          if (!disposed && bootstrapGuard.isCurrent(token)) {
            commit(projectSessionIntoState(state, session, { consumeDeepLink: true }));
          }
        },
        { allowGuestLanding: true }
      );

      if (disposed || !bootstrapGuard.isCurrent(token)) {
        return;
      }

      if (!fresh) {
        commit({
          ...state,
          user: null,
          activeRole: "guest",
          headerTitle: "伴读学 · 访客体验",
          roleLabel: "访客体验",
          canSwitchRoles: false,
          tabs: [],
          activeTab: "",
          parentStudents: [],
          selectedParentStudentId: 0,
          guestRefreshNonce: state.guestRefreshNonce + 1,
          workspaceError: ""
        });
        return;
      }

      if (fresh.user.active_role === "manager") {
        commit({
          ...state,
          managerRefreshNonce: state.managerRefreshNonce + 1,
          parentStudents: [],
          selectedParentStudentId: 0,
          workspaceError: ""
        });
      } else if (fresh.user.active_role === "tutor") {
        commit({
          ...state,
          tutorRefreshNonce: state.tutorRefreshNonce + 1,
          parentStudents: [],
          selectedParentStudentId: 0,
          workspaceError: ""
        });
      } else if (fresh.user.active_role === "parent") {
        const { students } = await ports.backend.fetchParentStudents();
        if (disposed || !bootstrapGuard.isCurrent(token)) {
          return;
        }
        const preferredId = state.deepLinkStudentId || state.selectedParentStudentId;
        const selected = students.find((s) => s.id === preferredId) || students[0] || null;
        commit({
          ...state,
          parentStudents: students,
          selectedParentStudentId: selected ? selected.id : 0,
          deepLinkStudentId: 0,
          parentRefreshNonce: state.parentRefreshNonce + 1,
          workspaceError: ""
        });
      } else {
        commit({
          ...state,
          parentStudents: [],
          selectedParentStudentId: 0,
          guestRefreshNonce: state.guestRefreshNonce + 1,
          workspaceError: ""
        });
      }
    } catch (error) {
      if (disposed || !bootstrapGuard.isCurrent(token)) {
        return;
      }
      if (error instanceof ApiRequestError) {
        commit({ ...state, workspaceError: error.message });
      }
    }
  }

  function openRoleSwitch(): void {
    if (disposed) {
      return;
    }
    host.navigateTo("/pages/role-switch/index");
  }

  function selectTab(key: string): void {
    if (disposed || !key) {
      return;
    }
    // Tutor's 4th tab ("切换视角") opens the role switcher in a single tap.
    if (key === "profile") {
      openRoleSwitch();
      return;
    }
    const tabItem = state.tabs.find((t) => t.key === key);
    commit({
      ...state,
      activeTab: key,
      activeTabLabel: tabItem ? tabItem.label : state.headerTitle,
      activeTabDescription: WORKSPACE_TAB_DESCRIPTIONS[key] || ""
    });
  }

  function selectParentStudent(studentId: number): void {
    if (disposed || !studentId) {
      return;
    }
    commit({ ...state, selectedParentStudentId: studentId });
  }

  function openShareSheet(payload: ShareSheetPayload): void {
    if (disposed || !payload) {
      return;
    }
    commit({ ...state, activeShareSheet: payload });
  }

  function closeShareSheet(): void {
    if (disposed) {
      return;
    }
    commit({ ...state, activeShareSheet: null });
  }

  function openPosterModal(detail?: OpenPosterEventDetail | null): void {
    if (disposed || !state.selectedParentStudentId) {
      return;
    }
    const payload = detail || {};
    commit({
      ...state,
      posterModalVisible: true,
      posterModalTheme: payload.theme || "growth_report",
      posterDailyReportId: Number(payload.dailyReportId || 0),
      posterGrowthReportId: Number(payload.growthReportId || 0),
      posterStudentBadgeId: Number(payload.studentBadgeId || 0)
    });
  }

  function closePosterModal(): void {
    if (disposed) {
      return;
    }
    commit({ ...state, posterModalVisible: false });
  }

  function previewDevShareTarget(): void {
    const path = state.activeShareSheet?.devPreviewPath;
    if (disposed || !path) {
      return;
    }
    commit({ ...state, activeShareSheet: null });
    host.navigateTo(path);
  }

  function buildShareAppMessage(): WorkspaceShareMessage {
    const sheet = state.activeShareSheet;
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

  function dispose(): void {
    disposed = true;
    bootstrapGuard.invalidate();
  }

  return {
    getState: () => state,
    applyLaunchQuery,
    setHeaderTotalHeight,
    bootstrap,
    selectTab,
    openRoleSwitch,
    selectParentStudent,
    openShareSheet,
    closeShareSheet,
    openPosterModal,
    closePosterModal,
    previewDevShareTarget,
    buildShareAppMessage,
    dispose
  };
}
