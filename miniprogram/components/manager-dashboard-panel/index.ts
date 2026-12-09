import { ApiClient, ApiRequestError } from "../../services/api";
import { ShareSheetPayload } from "../../types/share";
import {
  ManagerSupervisionDashboardPayload,
  SupervisionCampusOption,
  SupervisionCareGroupProgress,
  SupervisionSummary,
  SupervisionUnreadReportItem,
  SupervisionUnsentStudentItem
} from "../../types/supervision";
import { getTodayIsoDate, shiftIsoDate } from "../../utils/date";

const EMPTY_SUMMARY: SupervisionSummary = {
  total_in_care: 0,
  pending_count: 0,
  leave_count: 0,
  arrived_count: 0,
  in_campus_count: 0,
  departed_count: 0,
  expected_report_count: 0,
  sent_report_count: 0,
  unsent_report_count: 0,
  parent_read_count: 0,
  unread_report_count: 0,
  attendance_rate_percent: 0,
  report_send_rate_percent: 0,
  parent_read_rate_percent: 0
};

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    loading: false,
    errorMessage: "",
    todayDate: getTodayIsoDate(),
    selectedDate: getTodayIsoDate(),
    isToday: true,
    selectedCampusId: 0,
    selectedCampusName: "全部校区",
    selectedCareGroupId: 0,
    selectedCareGroupName: "",
    campuses: [] as SupervisionCampusOption[],
    summary: EMPTY_SUMMARY as SupervisionSummary,
    careGroups: [] as SupervisionCareGroupProgress[],
    unsentStudents: [] as SupervisionUnsentStudentItem[],
    unreadReports: [] as SupervisionUnreadReportItem[],
    drawerVisible: false,
    drawerStudentId: 0
  },

  lifetimes: {
    attached() {
      const today = getTodayIsoDate();
      this.setData({
        todayDate: today,
        selectedDate: today,
        isToday: true
      });
      this.loadDashboard();
    }
  },

  observers: {
    refreshNonce(nonce: number) {
      if (nonce > 0) {
        this.loadDashboard();
      }
    }
  },

  methods: {
    async loadDashboard() {
      const self = this as unknown as { _reqSeq?: number };
      const reqSeq = (self._reqSeq || 0) + 1;
      self._reqSeq = reqSeq;

      this.setData({ loading: true, errorMessage: "" });
      try {
        const payload: ManagerSupervisionDashboardPayload =
          await ApiClient.fetchManagerSupervisionDashboard({
            campus_id: this.data.selectedCampusId > 0 ? this.data.selectedCampusId : undefined,
            care_group_id:
              this.data.selectedCareGroupId > 0 ? this.data.selectedCareGroupId : undefined,
            date: this.data.selectedDate
          });

        if (self._reqSeq !== reqSeq) {
          return;
        }

        this.setData({
          selectedDate: payload.report_date,
          isToday: payload.is_today,
          selectedCampusId: payload.selected_campus_id || 0,
          selectedCampusName: payload.selected_campus_name || "全部校区",
          selectedCareGroupId: payload.selected_care_group_id || 0,
          selectedCareGroupName: payload.selected_care_group_name || "",
          campuses: payload.campuses || [],
          summary: payload.summary || EMPTY_SUMMARY,
          careGroups: payload.care_groups || [],
          unsentStudents: payload.unsent_arrived_students || [],
          unreadReports: payload.unread_sent_reports || [],
          errorMessage: ""
        });
      } catch (error) {
        if (self._reqSeq !== reqSeq) {
          return;
        }
        this.setData({
          errorMessage:
            error instanceof ApiRequestError
              ? error.message
              : "加载督办看板数据失败，请点击刷新重试"
        });
      } finally {
        if (self._reqSeq === reqSeq) {
          this.setData({ loading: false });
        }
      }
    },

    onSelectCampus(event: WechatMiniprogram.TouchEvent) {
      const campusId = Number(event.currentTarget.dataset.id || 0);
      if (campusId === this.data.selectedCampusId && this.data.selectedCareGroupId === 0) {
        return;
      }
      this.setData({
        selectedCampusId: campusId,
        selectedCareGroupId: 0,
        selectedCareGroupName: ""
      });
      this.loadDashboard();
    },

    onToggleCareGroupFilter(event: WechatMiniprogram.TouchEvent) {
      const groupId = Number(event.currentTarget.dataset.id || 0);
      if (!groupId) {
        return;
      }
      const nextId = this.data.selectedCareGroupId === groupId ? 0 : groupId;
      this.setData({
        selectedCareGroupId: nextId,
        selectedCareGroupName: nextId === 0 ? "" : this.data.selectedCareGroupName
      });
      this.loadDashboard();
    },

    onClearCareGroupFilter() {
      if (this.data.selectedCareGroupId === 0) {
        return;
      }
      this.setData({
        selectedCareGroupId: 0,
        selectedCareGroupName: ""
      });
      this.loadDashboard();
    },

    onPrevDate() {
      const nextDate = shiftIsoDate(this.data.selectedDate, -1);
      this.setData({ selectedDate: nextDate });
      this.loadDashboard();
    },

    onNextDate() {
      if (this.data.selectedDate >= this.data.todayDate) {
        return;
      }
      const nextDate = shiftIsoDate(this.data.selectedDate, 1);
      const clamped = nextDate > this.data.todayDate ? this.data.todayDate : nextDate;
      this.setData({ selectedDate: clamped });
      this.loadDashboard();
    },

    onPickDate(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const picked = (event.detail?.value || "").trim();
      if (!picked || picked === this.data.selectedDate) {
        return;
      }
      this.setData({ selectedDate: picked });
      this.loadDashboard();
    },

    onResetToday() {
      const today = getTodayIsoDate();
      this.setData({
        todayDate: today,
        selectedDate: today
      });
      this.loadDashboard();
    },

    onRefresh() {
      this.loadDashboard();
    },

    onOpenProxyReportDrawer(event: WechatMiniprogram.TouchEvent) {
      const studentId = Number(event.currentTarget.dataset.studentId || 0);
      if (!studentId) {
        return;
      }
      this.setData({
        drawerVisible: true,
        drawerStudentId: studentId
      });
    },

    onCloseReportDrawer() {
      this.setData({
        drawerVisible: false,
        drawerStudentId: 0
      });
    },

    onReportUpdated() {
      this.loadDashboard();
    },

    onRelayShareSheet(event: WechatMiniprogram.CustomEvent<{ payload: ShareSheetPayload }>) {
      if (event.detail?.payload) {
        this.triggerEvent("openshare", { payload: event.detail.payload });
      }
    }
  }
});
