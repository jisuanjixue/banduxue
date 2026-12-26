// Pure TypeScript Tutor Roster ("接校日报") state-flow module.
// Owns care-group switching, item decoration, status filtering, multi-select batch counts,
// single/batch check-in & check-out, pinned next-day note acknowledgement, primary-parent
// invitation, and child drawer/modal routing with zero direct wx.* or ApiClient imports.

import {
  TutorAttendanceActionResult,
  TutorAvailableCareGroup,
  TutorRosterItem,
  TutorRosterPayload,
  TutorSelectedCareGroup
} from "../types/attendance";
// 复用 types/family.ts 中与 ApiClient、buildInvitationSharePayload 对齐的规范邀请类型
import { ParentInvitationIssued } from "../types/family";
import {
  buildAttendanceSharePayload,
  buildInvitationSharePayload,
  ShareSheetPayload
} from "../types/share";
import { StudentItem } from "../types/student";
import { formatApiError, RequestGuard } from "../utils/request-guard";

export type RosterStatusFilter = "all" | "pending" | "arrived" | "departed" | "leave";

export interface DecoratedRosterItem extends TutorRosterItem {
  selected: boolean;
  selectable_for_batch: boolean;
  avatar_char: string;
}

export interface TutorRosterViewState {
  loading: boolean;
  submitting: boolean;
  attendanceDate: string;
  currentOperatorName: string;
  selectedCareGroup: TutorSelectedCareGroup | null;
  availableCareGroups: TutorAvailableCareGroup[];
  careGroupOptions: string[];
  selectedCareGroupIndex: number;
  summary: TutorRosterPayload["summary"];
  expiringSoonStudents: StudentItem[];
  expiredUninvitedStudents: StudentItem[];
  statusFilter: RosterStatusFilter;
  items: DecoratedRosterItem[];
  visibleItems: DecoratedRosterItem[];
  moreSheetVisible: boolean;
  activeMoreStudent: DecoratedRosterItem | null;
  multiSelectMode: boolean;
  selectedStudentIds: number[];
  selectedPendingCount: number;
  selectedArrivedCount: number;
  reportDrawerVisible: boolean;
  activeReportStudentId: number;
  redeemModalVisible: boolean;
  redeemStudentId: number;
  redeemStudentName: string;
  growthDrawerVisible: boolean;
  growthStudentId: number;
  growthStudentName: string;
  profileDrawerVisible: boolean;
  profileStudentId: number;
  profileStudentName: string;
  noticeMessage: string;
  errorMessage: string;
}

export interface TutorRosterBackendPort {
  fetchTutorAttendances(params?: { care_group_id?: number; date?: string }): Promise<TutorRosterPayload>;
  checkInStudents(payload: {
    student_id?: number;
    student_ids?: number[];
    attendance_date?: string;
  }): Promise<TutorAttendanceActionResult>;
  checkOutStudents(payload: {
    student_id?: number;
    student_ids?: number[];
    attendance_date?: string;
  }): Promise<TutorAttendanceActionResult>;
  issuePrimaryParentInvitation(studentId: number): Promise<{ invitation: ParentInvitationIssued }>;
  acknowledgeNextDayNote(reportId: number): Promise<unknown>;
}

export interface TutorRosterSink {
  render(patch: Partial<TutorRosterViewState>): void;
  openShare(payload: ShareSheetPayload): void;
}

export interface TutorRosterFlow {
  getState(): TutorRosterViewState;
  dispose(): void;
  loadRoster(careGroupId?: number): Promise<boolean>;
  refreshRoster(): Promise<boolean>;
  reloadCurrentGroup(): Promise<boolean>;
  selectCareGroupByIndex(index: number): Promise<void>;
  toggleStatusFilter(rawStatus: string): void;
  resetStatusFilter(): void;
  toggleMultiSelectMode(): void;
  toggleSelectStudent(studentId: number): void;
  singleCheckIn(studentId: number): Promise<void>;
  singleCheckOut(studentId: number): Promise<void>;
  batchCheckInAllPending(): Promise<void>;
  batchSelectedCheckIn(): Promise<void>;
  batchSelectedCheckOut(): Promise<void>;
  shareAttendanceCard(studentId: number): void;
  invitePrimaryParent(studentId: number): Promise<void>;
  acknowledgePinnedNote(reportId: number): Promise<void>;
  openMoreSheet(studentId: number): void;
  closeMoreSheet(): void;
  tapMoreAction(action: string): void;
  openReportDrawer(studentId: number): void;
  closeReportDrawer(): void;
  openRedeemModal(studentId: number, name: string): void;
  closeRedeemModal(): void;
  openGrowthDrawer(studentId: number, name: string): void;
  closeGrowthDrawer(): void;
  openProfileDrawer(studentId: number, name: string): void;
  closeProfileDrawer(): void;
}

function createInitialState(): TutorRosterViewState {
  return {
    loading: false,
    submitting: false,
    attendanceDate: "",
    currentOperatorName: "",
    selectedCareGroup: null,
    availableCareGroups: [],
    careGroupOptions: [],
    selectedCareGroupIndex: 0,
    summary: {
      total_in_care: 0,
      pending_count: 0,
      leave_count: 0,
      arrived_count: 0,
      departed_count: 0
    },
    expiringSoonStudents: [],
    expiredUninvitedStudents: [],
    statusFilter: "all",
    items: [],
    visibleItems: [],
    moreSheetVisible: false,
    activeMoreStudent: null,
    multiSelectMode: false,
    selectedStudentIds: [],
    selectedPendingCount: 0,
    selectedArrivedCount: 0,
    reportDrawerVisible: false,
    activeReportStudentId: 0,
    redeemModalVisible: false,
    redeemStudentId: 0,
    redeemStudentName: "",
    growthDrawerVisible: false,
    growthStudentId: 0,
    growthStudentName: "",
    profileDrawerVisible: false,
    profileStudentId: 0,
    profileStudentName: "",
    noticeMessage: "",
    errorMessage: ""
  };
}

function decorateItems(items: TutorRosterItem[], selectedIds: number[]): DecoratedRosterItem[] {
  const selectedSet = new Set(selectedIds);
  return items.map((item) => ({
    ...item,
    selected: selectedSet.has(item.student_id),
    selectable_for_batch: item.status === "pending" || item.status === "arrived",
    avatar_char: (item.full_name || item.nickname || "学").slice(0, 1)
  }));
}

function filterItemsByStatus(
  items: DecoratedRosterItem[],
  filter: RosterStatusFilter
): DecoratedRosterItem[] {
  if (filter === "all") {
    return items;
  }
  return items.filter((item) => item.status === filter);
}

function computeSelectedCounts(items: DecoratedRosterItem[]): { pending: number; arrived: number } {
  let pending = 0;
  let arrived = 0;
  items.forEach((item) => {
    if (!item.selected) {
      return;
    }
    if (item.status === "pending") {
      pending += 1;
    } else if (item.status === "arrived") {
      arrived += 1;
    }
  });
  return { pending, arrived };
}

export function createTutorRosterFlow(
  backend: TutorRosterBackendPort,
  sink: TutorRosterSink
): TutorRosterFlow {
  let state: TutorRosterViewState = createInitialState();
  const rosterGuard = new RequestGuard();
  let disposed = false;

  function patch(next: Partial<TutorRosterViewState>): void {
    if (disposed) {
      return;
    }
    state = { ...state, ...next };
    sink.render(next);
  }

  function applyRosterPayload(payload: TutorRosterPayload): void {
    const groups = payload.available_care_groups || [];
    const careGroupOptions = groups.map((g) => {
      const tag = g.is_own_group ? "（本组）" : "（同校区临时顶班代管）";
      return `${g.name}${tag}`;
    });
    const selectedId = payload.selected_care_group?.id || 0;
    const idx = groups.findIndex((g) => g.id === selectedId);

    // Retain only valid selections that are still pending or arrived
    const validIds = new Set(
      (payload.items || [])
        .filter((item) => item.status === "pending" || item.status === "arrived")
        .map((item) => item.student_id)
    );
    const nextSelectedIds = state.selectedStudentIds.filter((id) => validIds.has(id));
    const decorated = decorateItems(payload.items || [], nextSelectedIds);
    const visibleItems = filterItemsByStatus(decorated, state.statusFilter);
    const counts = computeSelectedCounts(decorated);

    patch({
      attendanceDate: payload.attendance_date,
      currentOperatorName: payload.current_operator?.display_name || "当前辅导老师",
      selectedCareGroup: payload.selected_care_group,
      availableCareGroups: groups,
      careGroupOptions,
      selectedCareGroupIndex: idx >= 0 ? idx : 0,
      summary: payload.summary,
      expiringSoonStudents: payload.expiring_soon_students || [],
      expiredUninvitedStudents: payload.expired_uninvited_students || [],
      items: decorated,
      visibleItems,
      moreSheetVisible: false,
      activeMoreStudent: null,
      selectedStudentIds: nextSelectedIds,
      selectedPendingCount: counts.pending,
      selectedArrivedCount: counts.arrived
    });
  }

  async function loadRoster(careGroupId?: number): Promise<boolean> {
    if (disposed) {
      return false;
    }
    const token = rosterGuard.next();
    patch({ loading: true, errorMessage: "" });
    try {
      const payload = await backend.fetchTutorAttendances(
        careGroupId ? { care_group_id: careGroupId } : {}
      );
      if (disposed || !rosterGuard.isCurrent(token)) {
        return false;
      }
      applyRosterPayload(payload);
      return true;
    } catch (error) {
      if (!disposed && rosterGuard.isCurrent(token)) {
        patch({
          errorMessage: formatApiError(error, "加载今日出勤名单失败，请稍后重试")
        });
      }
      return false;
    } finally {
      if (!disposed && rosterGuard.isCurrent(token)) {
        patch({ loading: false });
      }
    }
  }

  async function runAttendanceAction(
    mode: "check_in" | "check_out",
    payload: { student_id?: number; student_ids?: number[] },
    exitMultiSelect = false
  ): Promise<void> {
    if (disposed || state.submitting) {
      return;
    }
    // Capture the care group active at mutation start so a mid-flight group switch
    // never receives a stale completion banner from the previous group.
    const startGroupId = state.selectedCareGroup?.id || 0;
    patch({ submitting: true, errorMessage: "", noticeMessage: "" });

    try {
      const res =
        mode === "check_in"
          ? await backend.checkInStudents({
              ...payload,
              attendance_date: state.attendanceDate || undefined
            })
          : await backend.checkOutStudents({
              ...payload,
              attendance_date: state.attendanceDate || undefined
            });
      if (disposed) {
        return;
      }

      const verb = mode === "check_in" ? "已安全到校签到" : "已离校签退";
      const skipPart =
        res.skipped_items.length > 0 ? `，自动跳过 ${res.skipped_items.length} 位` : "";
      const notice = `已为 ${res.updated_count} 位学员完成${verb}${skipPart}，微信通知已发往对应全体已绑定家长。`;

      const currentGroupId = state.selectedCareGroup?.id || 0;
      if (startGroupId > 0 && currentGroupId !== startGroupId) {
        return;
      }

      if (exitMultiSelect) {
        patch({
          multiSelectMode: false,
          selectedStudentIds: [],
          selectedPendingCount: 0,
          selectedArrivedCount: 0
        });
      }

      const applied = await loadRoster(startGroupId || undefined);
      if (applied && !disposed && (startGroupId === 0 || (state.selectedCareGroup?.id || 0) === startGroupId)) {
        patch({ noticeMessage: notice });
      }
    } catch (error) {
      if (!disposed) {
        patch({
          errorMessage: formatApiError(error, "更新出勤状态失败，请稍后重试")
        });
      }
    } finally {
      if (!disposed) {
        patch({ submitting: false });
      }
    }
  }

  async function invitePrimaryParent(studentId: number): Promise<void> {
    if (!studentId || disposed || state.submitting) {
      return;
    }
    patch({ submitting: true, errorMessage: "", noticeMessage: "" });
    try {
      const { invitation } = await backend.issuePrimaryParentInvitation(studentId);
      if (disposed) {
        return;
      }
      sink.openShare(buildInvitationSharePayload(invitation));
    } catch (error) {
      if (!disposed) {
        patch({
          errorMessage: formatApiError(error, "生成邀请卡片失败，请稍后重试")
        });
      }
    } finally {
      if (!disposed) {
        patch({ submitting: false });
      }
    }
  }

  return {
    getState() {
      return state;
    },

    dispose() {
      disposed = true;
      rosterGuard.invalidate();
    },

    loadRoster,

    refreshRoster() {
      patch({ noticeMessage: "", errorMessage: "" });
      return loadRoster(state.selectedCareGroup?.id);
    },

    reloadCurrentGroup() {
      return loadRoster(state.selectedCareGroup?.id);
    },

    async selectCareGroupByIndex(index: number) {
      const target = state.availableCareGroups[index];
      if (!target) {
        return;
      }
      patch({
        selectedCareGroupIndex: index,
        statusFilter: "all",
        moreSheetVisible: false,
        activeMoreStudent: null,
        multiSelectMode: false,
        selectedStudentIds: [],
        selectedPendingCount: 0,
        selectedArrivedCount: 0,
        noticeMessage: "",
        errorMessage: ""
      });
      await loadRoster(target.id);
    },

    toggleStatusFilter(rawStatus: string) {
      if (
        rawStatus !== "pending" &&
        rawStatus !== "arrived" &&
        rawStatus !== "departed" &&
        rawStatus !== "leave"
      ) {
        return;
      }
      // 再次点击当前已激活的状态块即可一键恢复全部名单
      const nextFilter: RosterStatusFilter = state.statusFilter === rawStatus ? "all" : rawStatus;
      patch({
        statusFilter: nextFilter,
        visibleItems: filterItemsByStatus(state.items, nextFilter)
      });
    },

    resetStatusFilter() {
      patch({
        statusFilter: "all",
        visibleItems: state.items
      });
    },

    toggleMultiSelectMode() {
      const next = !state.multiSelectMode;
      const cleared = next ? state.selectedStudentIds : [];
      const decorated = decorateItems(state.items, cleared);
      const counts = computeSelectedCounts(decorated);
      patch({
        multiSelectMode: next,
        selectedStudentIds: cleared,
        items: decorated,
        visibleItems: filterItemsByStatus(decorated, state.statusFilter),
        selectedPendingCount: counts.pending,
        selectedArrivedCount: counts.arrived,
        noticeMessage: "",
        errorMessage: ""
      });
    },

    toggleSelectStudent(studentId: number) {
      if (!studentId) {
        return;
      }
      const exists = state.selectedStudentIds.includes(studentId);
      const nextIds = exists
        ? state.selectedStudentIds.filter((id) => id !== studentId)
        : [...state.selectedStudentIds, studentId];
      const decorated = decorateItems(state.items, nextIds);
      const counts = computeSelectedCounts(decorated);
      patch({
        selectedStudentIds: nextIds,
        items: decorated,
        visibleItems: filterItemsByStatus(decorated, state.statusFilter),
        selectedPendingCount: counts.pending,
        selectedArrivedCount: counts.arrived
      });
    },

    async singleCheckIn(studentId: number) {
      if (!studentId || state.submitting) {
        return;
      }
      await runAttendanceAction("check_in", { student_id: studentId });
    },

    async singleCheckOut(studentId: number) {
      if (!studentId || state.submitting) {
        return;
      }
      await runAttendanceAction("check_out", { student_id: studentId });
    },

    async batchCheckInAllPending() {
      if (state.submitting) {
        return;
      }
      const pendingIds = state.items
        .filter((item) => item.status === "pending")
        .map((item) => item.student_id);

      if (pendingIds.length === 0) {
        patch({
          noticeMessage: "当前晚托组没有待接校签到的学员（已请假学员已自动跳过）。",
          errorMessage: ""
        });
        return;
      }
      await runAttendanceAction("check_in", { student_ids: pendingIds });
    },

    async batchSelectedCheckIn() {
      if (state.submitting) {
        return;
      }
      const targetIds = state.items
        .filter((item) => item.selected && item.status === "pending")
        .map((item) => item.student_id);
      if (targetIds.length === 0) {
        patch({ errorMessage: "请先勾选至少一位“待接校”学员" });
        return;
      }
      await runAttendanceAction("check_in", { student_ids: targetIds }, true);
    },

    async batchSelectedCheckOut() {
      if (state.submitting) {
        return;
      }
      const targetIds = state.items
        .filter((item) => item.selected && item.status === "arrived")
        .map((item) => item.student_id);
      if (targetIds.length === 0) {
        patch({ errorMessage: "请先勾选至少一位“已安全到校”学员" });
        return;
      }
      await runAttendanceAction("check_out", { student_ids: targetIds }, true);
    },

    shareAttendanceCard(studentId: number) {
      const item = state.items.find((row) => row.student_id === studentId);
      if (!item) {
        return;
      }
      sink.openShare(buildAttendanceSharePayload(item.share_card));
    },

    invitePrimaryParent,

    async acknowledgePinnedNote(reportId: number) {
      if (!reportId || disposed || state.submitting) {
        return;
      }
      const startGroupId = state.selectedCareGroup?.id || 0;
      patch({ submitting: true, errorMessage: "", noticeMessage: "" });
      try {
        await backend.acknowledgeNextDayNote(reportId);
        if (disposed) {
          return;
        }
        const applied = await loadRoster(startGroupId || undefined);
        if (applied && !disposed && (startGroupId === 0 || (state.selectedCareGroup?.id || 0) === startGroupId)) {
          patch({ noticeMessage: "已标记该条家长“明日叮嘱”为已知悉。" });
        }
      } catch (error) {
        if (!disposed) {
          patch({
            errorMessage: formatApiError(error, "标记已知悉失败，请重试")
          });
        }
      } finally {
        if (!disposed) {
          patch({ submitting: false });
        }
      }
    },

    openMoreSheet(studentId: number) {
      const item = state.items.find((row) => row.student_id === studentId) || null;
      if (!item) {
        return;
      }
      patch({
        activeMoreStudent: item,
        moreSheetVisible: true
      });
    },

    closeMoreSheet() {
      patch({ moreSheetVisible: false });
    },

    tapMoreAction(action: string) {
      const student = state.activeMoreStudent;
      if (!student) {
        return;
      }
      patch({ moreSheetVisible: false });

      if (action === "share") {
        sink.openShare(buildAttendanceSharePayload(student.share_card));
        return;
      }
      if (action === "redeem") {
        patch({
          redeemStudentId: student.student_id,
          redeemStudentName: student.nickname,
          redeemModalVisible: true
        });
        return;
      }
      if (action === "growth") {
        patch({
          growthStudentId: student.student_id,
          growthStudentName: student.nickname,
          growthDrawerVisible: true
        });
        return;
      }
      if (action === "profile") {
        patch({
          profileStudentId: student.student_id,
          profileStudentName: student.nickname,
          profileDrawerVisible: true
        });
        return;
      }
      if (action === "invite") {
        invitePrimaryParent(student.student_id);
      }
    },

    openReportDrawer(studentId: number) {
      if (!studentId) {
        return;
      }
      patch({
        activeReportStudentId: studentId,
        reportDrawerVisible: true
      });
    },

    closeReportDrawer() {
      patch({ reportDrawerVisible: false });
    },

    openRedeemModal(studentId: number, name: string) {
      if (!studentId) {
        return;
      }
      patch({
        redeemStudentId: studentId,
        redeemStudentName: name,
        redeemModalVisible: true
      });
    },

    closeRedeemModal() {
      patch({ redeemModalVisible: false });
    },

    openGrowthDrawer(studentId: number, name: string) {
      if (!studentId) {
        return;
      }
      patch({
        growthStudentId: studentId,
        growthStudentName: name,
        growthDrawerVisible: true
      });
    },

    closeGrowthDrawer() {
      patch({ growthDrawerVisible: false });
    },

    openProfileDrawer(studentId: number, name: string) {
      if (!studentId) {
        return;
      }
      patch({
        profileStudentId: studentId,
        profileStudentName: name,
        profileDrawerVisible: true
      });
    },

    closeProfileDrawer() {
      patch({ profileDrawerVisible: false });
    }
  };
}
