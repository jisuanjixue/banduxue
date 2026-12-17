import { ApiClient, ApiRequestError } from "../../services/api";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";
import {
  TutorAvailableCareGroup,
  TutorRosterItem,
  TutorRosterPayload,
  TutorSelectedCareGroup
} from "../../types/attendance";
import { buildAttendanceSharePayload, buildInvitationSharePayload } from "../../types/share";
import { StudentItem } from "../../types/student";

type RosterStatusFilter = "all" | "pending" | "arrived" | "departed" | "leave";

interface DecoratedRosterItem extends TutorRosterItem {
  selected: boolean;
  selectable_for_batch: boolean;
  avatar_char: string;
}

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    loading: false,
    submitting: false,
    attendanceDate: "",
    currentOperatorName: "",
    selectedCareGroup: null as TutorSelectedCareGroup | null,
    availableCareGroups: [] as TutorAvailableCareGroup[],
    careGroupOptions: [] as string[],
    selectedCareGroupIndex: 0,
    summary: {
      total_in_care: 0,
      pending_count: 0,
      leave_count: 0,
      arrived_count: 0,
      departed_count: 0
    },
    expiringSoonStudents: [] as StudentItem[],
    expiredUninvitedStudents: [] as StudentItem[],
    statusFilter: "all" as RosterStatusFilter,
    items: [] as DecoratedRosterItem[],
    visibleItems: [] as DecoratedRosterItem[],
    moreSheetVisible: false,
    activeMoreStudent: null as DecoratedRosterItem | null,
    multiSelectMode: false,
    selectedStudentIds: [] as number[],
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
  },

  lifetimes: {
    attached() {
      this.loadRoster();
    }
  },

  observers: {
    refreshNonce(val: number) {
      if (val > 0) {
        const currentId = this.data.selectedCareGroup?.id;
        this.loadRoster(currentId);
      }
    }
  },

  methods: {
    async loadRoster(careGroupId?: number) {
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ loading: true, errorMessage: "" });
      try {
        const payload = await ApiClient.fetchTutorAttendances(
          careGroupId ? { care_group_id: careGroupId } : {}
        );
        if (!guard.isCurrent(token)) {
          return;
        }
        this.applyRosterPayload(payload);
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载今日出勤名单失败，请稍后重试")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    applyRosterPayload(payload: TutorRosterPayload) {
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
      const nextSelectedIds = this.data.selectedStudentIds.filter((id) => validIds.has(id));
      const decorated = this.decorateItems(payload.items || [], nextSelectedIds);
      const visibleItems = this.filterItemsByStatus(decorated, this.data.statusFilter);
      const counts = this.computeSelectedCounts(decorated);

      this.setData({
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
    },

    decorateItems(items: TutorRosterItem[], selectedIds: number[]): DecoratedRosterItem[] {
      const selectedSet = new Set(selectedIds);
      return items.map((item) => ({
        ...item,
        selected: selectedSet.has(item.student_id),
        selectable_for_batch: item.status === "pending" || item.status === "arrived",
        avatar_char: (item.full_name || item.nickname || "学").slice(0, 1)
      }));
    },

    filterItemsByStatus(
      items: DecoratedRosterItem[],
      filter: RosterStatusFilter
    ): DecoratedRosterItem[] {
      if (filter === "all") {
        return items;
      }
      return items.filter((item) => item.status === filter);
    },

    computeSelectedCounts(items: DecoratedRosterItem[]): { pending: number; arrived: number } {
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
    },

    onCareGroupChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const idx = Number(event.detail?.value || 0);
      const target = this.data.availableCareGroups[idx];
      if (!target) {
        return;
      }
      this.setData({
        selectedCareGroupIndex: idx,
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
      this.loadRoster(target.id);
    },

    onSelectStatusFilter(event: WechatMiniprogram.TouchEvent) {
      const raw = String(event.currentTarget.dataset.status || "");
      if (raw !== "pending" && raw !== "arrived" && raw !== "departed" && raw !== "leave") {
        return;
      }
      // 再次点击当前已激活的状态块即可一键恢复全部名单
      const nextFilter: RosterStatusFilter = this.data.statusFilter === raw ? "all" : raw;
      this.setData({
        statusFilter: nextFilter,
        visibleItems: this.filterItemsByStatus(this.data.items, nextFilter)
      });
    },

    onResetStatusFilter() {
      this.setData({
        statusFilter: "all",
        visibleItems: this.data.items
      });
    },

    onToggleMultiSelectMode() {
      const next = !this.data.multiSelectMode;
      const cleared = next ? this.data.selectedStudentIds : [];
      const decorated = this.decorateItems(this.data.items, cleared);
      const counts = this.computeSelectedCounts(decorated);
      this.setData({
        multiSelectMode: next,
        selectedStudentIds: cleared,
        items: decorated,
        visibleItems: this.filterItemsByStatus(decorated, this.data.statusFilter),
        selectedPendingCount: counts.pending,
        selectedArrivedCount: counts.arrived,
        noticeMessage: "",
        errorMessage: ""
      });
    },

    onToggleSelectStudent(event: WechatMiniprogram.TouchEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      if (!studentId) {
        return;
      }
      const exists = this.data.selectedStudentIds.includes(studentId);
      const nextIds = exists
        ? this.data.selectedStudentIds.filter((id) => id !== studentId)
        : [...this.data.selectedStudentIds, studentId];
      const decorated = this.decorateItems(this.data.items, nextIds);
      const counts = this.computeSelectedCounts(decorated);
      this.setData({
        selectedStudentIds: nextIds,
        items: decorated,
        visibleItems: this.filterItemsByStatus(decorated, this.data.statusFilter),
        selectedPendingCount: counts.pending,
        selectedArrivedCount: counts.arrived
      });
    },

    async onSingleCheckIn(event: WechatMiniprogram.TouchEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      if (!studentId || this.data.submitting) {
        return;
      }
      await this.runAttendanceAction("check_in", { student_id: studentId });
    },

    async onSingleCheckOut(event: WechatMiniprogram.TouchEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      if (!studentId || this.data.submitting) {
        return;
      }
      await this.runAttendanceAction("check_out", { student_id: studentId });
    },

    async onBatchCheckInAllPending() {
      if (this.data.submitting) {
        return;
      }
      const pendingIds = this.data.items
        .filter((item) => item.status === "pending")
        .map((item) => item.student_id);

      if (pendingIds.length === 0) {
        this.setData({
          noticeMessage: "当前晚托组没有待接校签到的学员（已请假学员已自动跳过）。",
          errorMessage: ""
        });
        return;
      }

      await this.runAttendanceAction("check_in", { student_ids: pendingIds });
    },

    async onBatchSelectedCheckIn() {
      if (this.data.submitting) {
        return;
      }
      const targetIds = this.data.items
        .filter((item) => item.selected && item.status === "pending")
        .map((item) => item.student_id);
      if (targetIds.length === 0) {
        this.setData({ errorMessage: "请先勾选至少一位“待接校”学员" });
        return;
      }
      await this.runAttendanceAction("check_in", { student_ids: targetIds }, true);
    },

    async onBatchSelectedCheckOut() {
      if (this.data.submitting) {
        return;
      }
      const targetIds = this.data.items
        .filter((item) => item.selected && item.status === "arrived")
        .map((item) => item.student_id);
      if (targetIds.length === 0) {
        this.setData({ errorMessage: "请先勾选至少一位“已安全到校”学员" });
        return;
      }
      await this.runAttendanceAction("check_out", { student_ids: targetIds }, true);
    },

    async runAttendanceAction(
      mode: "check_in" | "check_out",
      payload: { student_id?: number; student_ids?: number[] },
      exitMultiSelect = false
    ) {
      this.setData({ submitting: true, errorMessage: "", noticeMessage: "" });
      try {
        const res =
          mode === "check_in"
            ? await ApiClient.checkInStudents({
                ...payload,
                attendance_date: this.data.attendanceDate || undefined
              })
            : await ApiClient.checkOutStudents({
                ...payload,
                attendance_date: this.data.attendanceDate || undefined
              });

        const verb = mode === "check_in" ? "已安全到校签到" : "已离校签退";
        const skipPart =
          res.skipped_items.length > 0 ? `，自动跳过 ${res.skipped_items.length} 位` : "";
        const notice = `已为 ${res.updated_count} 位学员完成${verb}${skipPart}，微信通知已发往对应全体已绑定家长。`;

        if (exitMultiSelect) {
          this.setData({
            multiSelectMode: false,
            selectedStudentIds: [],
            selectedPendingCount: 0,
            selectedArrivedCount: 0
          });
        }

        await this.loadRoster(this.data.selectedCareGroup?.id);
        this.setData({ noticeMessage: notice });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "更新出勤状态失败，请稍后重试";
        this.setData({ errorMessage: message });
      } finally {
        this.setData({ submitting: false });
      }
    },

    onShareAttendanceCard(event: WechatMiniprogram.TouchEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.items.find((row) => row.student_id === studentId);
      if (!item) {
        return;
      }
      this.triggerEvent("openshare", { payload: buildAttendanceSharePayload(item.share_card) });
    },

    async onInvitePrimaryParent(event: WechatMiniprogram.TouchEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      await this.invitePrimaryParentById(studentId);
    },

    async invitePrimaryParentById(studentId: number) {
      if (!studentId || this.data.submitting) {
        return;
      }
      this.setData({ errorMessage: "", noticeMessage: "" });
      try {
        const { invitation } = await ApiClient.issuePrimaryParentInvitation(studentId);
        this.triggerEvent("openshare", { payload: buildInvitationSharePayload(invitation) });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "生成邀请卡片失败，请稍后重试";
        this.setData({ errorMessage: message });
      }
    },

    onOpenMoreSheet(event: WechatMiniprogram.TouchEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.items.find((row) => row.student_id === studentId) || null;
      if (!item) {
        return;
      }
      this.setData({
        activeMoreStudent: item,
        moreSheetVisible: true
      });
    },

    onCloseMoreSheet() {
      this.setData({ moreSheetVisible: false });
    },

    onTapMoreAction(event: WechatMiniprogram.TouchEvent) {
      const action = String(event.currentTarget.dataset.action || "");
      const student = this.data.activeMoreStudent;
      if (!student) {
        return;
      }
      this.setData({ moreSheetVisible: false });

      if (action === "share") {
        this.triggerEvent("openshare", { payload: buildAttendanceSharePayload(student.share_card) });
        return;
      }
      if (action === "redeem") {
        this.setData({
          redeemStudentId: student.student_id,
          redeemStudentName: student.nickname,
          redeemModalVisible: true
        });
        return;
      }
      if (action === "growth") {
        this.setData({
          growthStudentId: student.student_id,
          growthStudentName: student.nickname,
          growthDrawerVisible: true
        });
        return;
      }
      if (action === "profile") {
        this.setData({
          profileStudentId: student.student_id,
          profileStudentName: student.nickname,
          profileDrawerVisible: true
        });
        return;
      }
      if (action === "invite") {
        this.invitePrimaryParentById(student.student_id);
      }
    },

    onRefreshRoster() {
      this.setData({ noticeMessage: "", errorMessage: "" });
      this.loadRoster(this.data.selectedCareGroup?.id);
    },

    onOpenReportDrawer(event: WechatMiniprogram.TouchEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      if (!studentId) {
        return;
      }
      this.setData({
        activeReportStudentId: studentId,
        reportDrawerVisible: true
      });
    },

    onCloseReportDrawer() {
      this.setData({ reportDrawerVisible: false });
    },

    onReportDrawerUpdated() {
      this.loadRoster(this.data.selectedCareGroup?.id);
    },

    onOpenRedeemModal(event: WechatMiniprogram.BaseEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      const name = String(event.currentTarget.dataset.name || "");
      if (!studentId) {
        return;
      }
      this.setData({
        redeemStudentId: studentId,
        redeemStudentName: name,
        redeemModalVisible: true
      });
    },

    onCloseRedeemModal() {
      this.setData({ redeemModalVisible: false });
    },

    onRedeemedPoints() {
      this.loadRoster(this.data.selectedCareGroup?.id);
    },

    onOpenGrowthDrawer(event: WechatMiniprogram.BaseEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      const name = String(event.currentTarget.dataset.name || "");
      if (!studentId) {
        return;
      }
      this.setData({
        growthStudentId: studentId,
        growthStudentName: name,
        growthDrawerVisible: true
      });
    },

    onCloseGrowthDrawer() {
      this.setData({ growthDrawerVisible: false });
    },

    onGrowthDrawerUpdated() {
      this.loadRoster(this.data.selectedCareGroup?.id);
    },

    onOpenProfileDrawer(event: WechatMiniprogram.BaseEvent) {
      const studentId = Number(event.currentTarget.dataset.id || 0);
      const name = String(event.currentTarget.dataset.name || "");
      if (!studentId) {
        return;
      }
      this.setData({
        profileStudentId: studentId,
        profileStudentName: name,
        profileDrawerVisible: true
      });
    },

    onCloseProfileDrawer() {
      this.setData({ profileDrawerVisible: false });
    },

    onProfileDrawerUpdated() {
      this.loadRoster(this.data.selectedCareGroup?.id);
    },

    onForwardShareSheet(event: WechatMiniprogram.CustomEvent) {
      this.triggerEvent("openshare", event.detail);
    },

    async onAcknowledgePinnedNote(event: WechatMiniprogram.CustomEvent<{ reportId: number }>) {
      const reportId = Number(event.detail?.reportId || 0);
      if (!reportId || this.data.submitting) {
        return;
      }
      this.setData({ submitting: true, errorMessage: "", noticeMessage: "" });
      try {
        await ApiClient.acknowledgeNextDayNote(reportId);
        await this.loadRoster(this.data.selectedCareGroup?.id);
        this.setData({ noticeMessage: "已标记该条家长“明日叮嘱”为已知悉。" });
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "标记已知悉失败，请重试"
        });
      } finally {
        this.setData({ submitting: false });
      }
    }
  }
});
