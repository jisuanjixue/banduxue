import { ApiClient } from "../../services/api";
import { ShareSheetPayload } from "../../types/share";
import {
  CampusLearningLoopComparison,
  LearningLoopMetrics,
  ManagerSupervisionDashboardPayload,
  SupervisionCampusOption,
  SupervisionCareGroupProgress,
  SupervisionSummary,
  SupervisionUnreadReportItem,
  SupervisionUnsentStudentItem
} from "../../types/supervision";
import { getTodayIsoDate, shiftIsoDate } from "../../utils/date";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";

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

const EMPTY_LOOP_METRICS: LearningLoopMetrics = {
  period_days: 7,
  period_start_date: "",
  period_end_date: "",
  completed_review_events_count: 0,
  overdue_backlog_count: 0,
  due_today_count: 0,
  review_on_time_rate_percent: 0,
  stage_3_review_attempts_count: 0,
  graduated_21d_count: 0,
  mastery_graduation_rate_percent: 0,
  guide_card_total_count: 0,
  guide_card_fallback_count: 0,
  guide_card_fallback_rate_percent: 0,
  guide_card_timeout_fallback_count: 0,
  guide_card_timeout_fallback_rate_percent: 0,
  guide_card_cache_hit_count: 0,
  guide_card_cache_hit_rate_percent: 0
};

const PERIOD_OPTIONS = [
  { days: 7, label: "近 7 天" },
  { days: 14, label: "近 14 天" },
  { days: 30, label: "近 30 天" }
];

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    loading: false,
    hasLoaded: false,
    errorMessage: "",
    todayDate: getTodayIsoDate(),
    selectedDate: getTodayIsoDate(),
    periodDays: 7,
    periodOptions: PERIOD_OPTIONS,
    isToday: true,
    scopeMode: "brand_owner" as "brand_owner" | "campus_manager",
    canViewAllCampuses: true,
    selectedCampusId: 0,
    selectedCampusName: "全部校区",
    selectedCareGroupId: 0,
    selectedCareGroupName: "",
    campuses: [] as SupervisionCampusOption[],
    summary: EMPTY_SUMMARY as SupervisionSummary,
    loopMetrics: EMPTY_LOOP_METRICS as LearningLoopMetrics,
    campusComparisons: [] as CampusLearningLoopComparison[],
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
      const guard = getComponentRequestGuard(this);
      const token = guard.next();

      this.setData({ loading: true, errorMessage: "" });
      try {
        const payload: ManagerSupervisionDashboardPayload =
          await ApiClient.fetchManagerSupervisionDashboard({
            campus_id: this.data.selectedCampusId > 0 ? this.data.selectedCampusId : undefined,
            care_group_id:
              this.data.selectedCareGroupId > 0 ? this.data.selectedCareGroupId : undefined,
            date: this.data.selectedDate,
            period_days: this.data.periodDays
          });

        if (!guard.isCurrent(token)) {
          return;
        }

        const resolvedCampuses = payload.campuses || [];
        const canViewAllCampuses = payload.can_view_all_campuses ?? true;
        const resolvedCampusId =
          payload.selected_campus_id ||
          (!canViewAllCampuses && resolvedCampuses.length === 1 ? resolvedCampuses[0].id : 0);

        this.setData({
          selectedDate: payload.report_date,
          periodDays: payload.period_days || this.data.periodDays,
          isToday: payload.is_today,
          scopeMode: payload.scope_mode || "brand_owner",
          canViewAllCampuses,
          selectedCampusId: resolvedCampusId,
          selectedCampusName: payload.selected_campus_name || "全部校区",
          selectedCareGroupId: payload.selected_care_group_id || 0,
          selectedCareGroupName: payload.selected_care_group_name || "",
          campuses: resolvedCampuses,
          summary: payload.summary || EMPTY_SUMMARY,
          loopMetrics: payload.learning_loop_metrics || EMPTY_LOOP_METRICS,
          campusComparisons: payload.campus_comparisons || [],
          careGroups: payload.care_groups || [],
          unsentStudents: payload.unsent_arrived_students || [],
          unreadReports: payload.unread_sent_reports || [],
          errorMessage: ""
        });
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载督办看板数据失败，请点击刷新重试")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false, hasLoaded: true });
        }
      }
    },

    onSelectCampus(event: WechatMiniprogram.TouchEvent) {
      const campusId = Number(event.currentTarget.dataset.id || 0);
      if (campusId === 0 && !this.data.canViewAllCampuses) {
        return;
      }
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

    onSelectPeriod(event: WechatMiniprogram.TouchEvent) {
      const days = Number(event.currentTarget.dataset.days || 7);
      if (days === this.data.periodDays) {
        return;
      }
      this.setData({ periodDays: days });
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
