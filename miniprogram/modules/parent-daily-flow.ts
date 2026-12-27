// Pure TypeScript Parent Daily Home ("今日学情") state-flow module.
// Owns composite daily overview loading, history date switching, warm quick reactions,
// next-day note submission, online leave request form/cancellation, and student-switch
// staleness protection with zero direct wx.* or ApiClient imports.

import { ParentAttendancePayload, ParentLeaveActionPayload } from "../types/attendance";
import {
  DailyReportRecord,
  DailyReportSummaryItem,
  ReadonlyExpiredNotice
} from "../types/daily-report";
import { addDaysIsoDate, getTodayIsoDate } from "../utils/date";
import { formatApiError, RequestGuard } from "../utils/request-guard";

const QUICK_LEAVE_REASONS = [
  "今晚家庭聚餐请假一天",
  "身体略有不适在家休息",
  "今日家人提前接走"
];

const DEFAULT_REACTION_PRESETS = ["老师辛苦了", "已阅，回家配合巩固"];

export interface ParentDailyOverviewResponse {
  resolved_date: string;
  attendance_summary: ParentAttendancePayload;
  readonly_expired_notice: ReadonlyExpiredNotice | null;
  report: DailyReportRecord | null;
  recent_reports: DailyReportSummaryItem[];
}

export interface ParentDailyViewState {
  loading: boolean;
  submitting: boolean;
  todayDate: string;
  tomorrowDate: string;
  selectedDate: string;
  summary: ParentAttendancePayload | null;
  dailyReport: DailyReportRecord | null;
  recentReports: DailyReportSummaryItem[];
  readonlyExpiredNotice: ReadonlyExpiredNotice | null;
  reactionPresets: string[];
  nextDayNoteInput: string;
  noteError: string;
  feedbackNotice: string;
  feedbackError: string;
  submittingFeedback: boolean;
  showLeaveForm: boolean;
  leaveDate: string;
  leaveMinDate: string;
  leaveReason: string;
  leaveReasonError: string;
  quickReasons: string[];
  noticeMessage: string;
  errorMessage: string;
}

export interface ParentDailyBackendPort {
  fetchParentDailyOverview(
    studentId: number,
    date?: string
  ): Promise<ParentDailyOverviewResponse>;
  reactToDailyReport(
    studentId: number,
    reportId: number,
    reaction: string
  ): Promise<{ report: DailyReportRecord }>;
  saveDailyReportNextDayNote(
    studentId: number,
    reportId: number,
    nextDayNote: string
  ): Promise<{ report: DailyReportRecord }>;
  submitLeaveRequest(
    studentId: number,
    payload: { attendance_date: string; reason: string }
  ): Promise<ParentLeaveActionPayload>;
  cancelLeaveRequest(studentId: number, leaveId: number): Promise<ParentLeaveActionPayload>;
}

export interface ParentDailyDeps {
  backend: ParentDailyBackendPort;
  previewImages(urls: string[], current: string): void;
}

export interface ParentDailySink {
  render(patch: Partial<ParentDailyViewState>): void;
  openPoster(detail: { theme: "daily_report"; dailyReportId: number }): void;
}

export interface ParentDailyFlow {
  getState(): ParentDailyViewState;
  dispose(): void;
  attach(studentId: number, initialDate: string): Promise<void>;
  syncStudentContext(studentId: number, initialDate: string): Promise<void>;
  setInitialDate(dateStr: string): Promise<void>;
  previewReportPhoto(currentUrl: string): void;
  selectHistoryReportDate(dateStr: string): Promise<void>;
  openDailyPoster(): void;
  tapReaction(reaction: string): Promise<void>;
  setNextDayNoteInput(value: string): void;
  submitNextDayNote(): Promise<void>;
  selectDate(dateStr: string): Promise<void>;
  refreshAttendance(): Promise<void>;
  openLeaveForm(): void;
  closeLeaveForm(): void;
  setLeaveDate(dateStr: string): void;
  setLeaveReason(value: string): void;
  pickQuickReason(reason: string): void;
  submitLeave(): Promise<void>;
  cancelLeave(): Promise<void>;
}

function createInitialState(): ParentDailyViewState {
  const today = getTodayIsoDate();
  return {
    loading: false,
    submitting: false,
    todayDate: today,
    tomorrowDate: addDaysIsoDate(1),
    selectedDate: today,
    summary: null,
    dailyReport: null,
    recentReports: [],
    readonlyExpiredNotice: null,
    reactionPresets: DEFAULT_REACTION_PRESETS,
    nextDayNoteInput: "",
    noteError: "",
    feedbackNotice: "",
    feedbackError: "",
    submittingFeedback: false,
    showLeaveForm: false,
    leaveDate: today,
    leaveMinDate: today,
    leaveReason: "",
    leaveReasonError: "",
    quickReasons: QUICK_LEAVE_REASONS,
    noticeMessage: "",
    errorMessage: ""
  };
}

export function createParentDailyFlow(
  deps: ParentDailyDeps,
  sink: ParentDailySink
): ParentDailyFlow {
  let state: ParentDailyViewState = createInitialState();
  let currentStudentId = 0;
  let lastStudentId = 0;
  const loadGuard = new RequestGuard();
  let disposed = false;

  function patch(next: Partial<ParentDailyViewState>): void {
    if (disposed) {
      return;
    }
    state = { ...state, ...next };
    sink.render(next);
  }

  async function loadOverview(studentId: number, dateStr?: string): Promise<void> {
    if (!studentId || disposed) {
      return;
    }
    const token = loadGuard.next();
    patch({ loading: true, errorMessage: "" });
    try {
      // Single server-side composite read resolves expired-student historical fallback atomically.
      const overview = await deps.backend.fetchParentDailyOverview(
        studentId,
        dateStr || undefined
      );
      if (disposed || !loadGuard.isCurrent(token) || currentStudentId !== studentId) {
        return;
      }
      const activeReport = overview.report;
      patch({
        summary: overview.attendance_summary,
        selectedDate: overview.resolved_date,
        dailyReport: activeReport,
        recentReports: overview.recent_reports || [],
        readonlyExpiredNotice: overview.readonly_expired_notice,
        reactionPresets:
          activeReport?.reaction_presets && activeReport.reaction_presets.length > 0
            ? activeReport.reaction_presets
            : DEFAULT_REACTION_PRESETS,
        nextDayNoteInput: activeReport?.next_day_note || "",
        noteError: "",
        feedbackNotice: "",
        feedbackError: ""
      });
    } catch (error) {
      if (!disposed && loadGuard.isCurrent(token) && currentStudentId === studentId) {
        patch({
          errorMessage: formatApiError(error, "加载学员到离校与学情日报失败，请稍后重试")
        });
      }
    } finally {
      if (!disposed && loadGuard.isCurrent(token)) {
        patch({ loading: false });
      }
    }
  }

  return {
    getState() {
      return state;
    },

    dispose() {
      disposed = true;
      loadGuard.invalidate();
    },

    async attach(studentId: number, initialDate: string) {
      const today = getTodayIsoDate();
      const targetDate = initialDate || today;
      currentStudentId = studentId > 0 ? studentId : 0;
      lastStudentId = currentStudentId;
      patch({
        todayDate: today,
        tomorrowDate: addDaysIsoDate(1),
        selectedDate: targetDate,
        leaveDate: targetDate >= today ? targetDate : today,
        leaveMinDate: today
      });
      if (currentStudentId > 0) {
        await loadOverview(currentStudentId, targetDate);
      }
    },

    async syncStudentContext(studentId: number, initialDate: string) {
      if (studentId <= 0 || disposed) {
        return;
      }
      const switchedStudent = lastStudentId !== studentId;
      currentStudentId = studentId;
      lastStudentId = studentId;
      const nextDate = switchedStudent
        ? initialDate || state.todayDate || getTodayIsoDate()
        : state.selectedDate;
      patch({
        selectedDate: nextDate,
        showLeaveForm: false,
        leaveReasonError: "",
        noticeMessage: "",
        errorMessage: ""
      });
      await loadOverview(studentId, nextDate);
    },

    async setInitialDate(dateStr: string) {
      if (!dateStr || dateStr === state.selectedDate || disposed) {
        return;
      }
      patch({ selectedDate: dateStr });
      if (currentStudentId > 0) {
        await loadOverview(currentStudentId, dateStr);
      }
    },

    previewReportPhoto(currentUrl: string) {
      deps.previewImages(
        (state.dailyReport?.photos || [])
          .map((p) => p.signed_url)
          .filter((url): url is string => Boolean(url)),
        currentUrl
      );
    },

    async selectHistoryReportDate(dateStr: string) {
      if (!dateStr || disposed) {
        return;
      }
      patch({
        selectedDate: dateStr,
        showLeaveForm: false,
        noticeMessage: "",
        errorMessage: ""
      });
      await loadOverview(currentStudentId, dateStr);
    },

    openDailyPoster() {
      sink.openPoster({
        theme: "daily_report",
        dailyReportId: state.dailyReport?.id || 0
      });
    },

    async tapReaction(reaction: string) {
      const targetStudentId = currentStudentId;
      const targetReportId = state.dailyReport?.id || 0;
      if (!targetStudentId || !targetReportId || !reaction || state.submittingFeedback || disposed) {
        return;
      }

      patch({ submittingFeedback: true, noteError: "", feedbackError: "", feedbackNotice: "" });
      try {
        const res = await deps.backend.reactToDailyReport(
          targetStudentId,
          targetReportId,
          reaction
        );
        // Guard against sibling-child or report switch mid-flight.
        if (
          disposed ||
          currentStudentId !== targetStudentId ||
          state.dailyReport?.id !== targetReportId
        ) {
          return;
        }
        patch({
          dailyReport: res.report,
          feedbackNotice: `已点亮“${reaction}”，辅导老师将实时收到您的暖心反馈。`
        });
      } catch (error) {
        if (
          !disposed &&
          currentStudentId === targetStudentId &&
          state.dailyReport?.id === targetReportId
        ) {
          patch({
            feedbackError: formatApiError(error, "提交暖心反馈失败，请重试")
          });
        }
      } finally {
        if (!disposed) {
          patch({ submittingFeedback: false });
        }
      }
    },

    setNextDayNoteInput(value: string) {
      patch({ nextDayNoteInput: value, noteError: "", feedbackError: "" });
    },

    async submitNextDayNote() {
      const targetStudentId = currentStudentId;
      const targetReportId = state.dailyReport?.id || 0;
      if (!targetStudentId || !targetReportId || state.submittingFeedback || disposed) {
        return;
      }
      const trimmed = state.nextDayNoteInput.trim();
      if (trimmed.length < 2) {
        patch({ noteError: "明日叮嘱请至少填写 2 个字" });
        return;
      }

      patch({ submittingFeedback: true, noteError: "", feedbackError: "", feedbackNotice: "" });
      try {
        const res = await deps.backend.saveDailyReportNextDayNote(
          targetStudentId,
          targetReportId,
          trimmed
        );
        if (
          disposed ||
          currentStudentId !== targetStudentId ||
          state.dailyReport?.id !== targetReportId
        ) {
          return;
        }
        patch({
          dailyReport: res.report,
          nextDayNoteInput: res.report.next_day_note || trimmed,
          feedbackNotice: "明日叮嘱已提交，将在次日辅导老师点名与作业卡片最顶端高亮置顶。"
        });
      } catch (error) {
        if (
          !disposed &&
          currentStudentId === targetStudentId &&
          state.dailyReport?.id === targetReportId
        ) {
          patch({
            noteError: formatApiError(error, "提交明日叮嘱失败，请重试")
          });
        }
      } finally {
        if (!disposed) {
          patch({ submittingFeedback: false });
        }
      }
    },

    async selectDate(dateStr: string) {
      if (!dateStr || disposed) {
        return;
      }
      patch({
        selectedDate: dateStr,
        leaveDate: dateStr >= state.todayDate ? dateStr : state.todayDate,
        showLeaveForm: false,
        noticeMessage: "",
        errorMessage: ""
      });
      await loadOverview(currentStudentId, dateStr);
    },

    async refreshAttendance() {
      patch({ noticeMessage: "", errorMessage: "" });
      await loadOverview(currentStudentId, state.selectedDate);
    },

    openLeaveForm() {
      const canSubmitSelected = Boolean(state.summary?.can_submit_leave);
      const minDate =
        state.selectedDate === state.todayDate && !canSubmitSelected
          ? state.tomorrowDate
          : state.todayDate;
      const targetDate =
        canSubmitSelected && state.selectedDate >= state.todayDate
          ? state.selectedDate
          : minDate;
      patch({
        showLeaveForm: true,
        leaveDate: targetDate,
        leaveMinDate: minDate,
        leaveReason: state.summary?.leave_request?.reason || "",
        leaveReasonError: "",
        noticeMessage: "",
        errorMessage: ""
      });
    },

    closeLeaveForm() {
      patch({
        showLeaveForm: false,
        leaveReasonError: ""
      });
    },

    setLeaveDate(dateStr: string) {
      if (dateStr) {
        patch({ leaveDate: dateStr });
      }
    },

    setLeaveReason(value: string) {
      patch({
        leaveReason: value,
        leaveReasonError: ""
      });
    },

    pickQuickReason(reason: string) {
      if (!reason) {
        return;
      }
      patch({
        leaveReason: reason,
        leaveReasonError: ""
      });
    },

    async submitLeave() {
      const targetStudentId = currentStudentId;
      if (!targetStudentId || state.submitting || disposed) {
        return;
      }
      const trimmed = state.leaveReason.trim();
      if (trimmed.length < 2) {
        patch({ leaveReasonError: "请至少输入 2 个字的请假原因说明" });
        return;
      }
      if (trimmed.length > 200) {
        patch({ leaveReasonError: "请假原因说明最多填写 200 个字符" });
        return;
      }

      patch({ submitting: true, leaveReasonError: "", errorMessage: "", noticeMessage: "" });
      try {
        const res = await deps.backend.submitLeaveRequest(targetStudentId, {
          attendance_date: state.leaveDate,
          reason: trimmed
        });
        // Prevent writing leave result onto a newly switched sibling child.
        if (disposed || currentStudentId !== targetStudentId) {
          return;
        }
        patch({
          summary: res.attendance_summary,
          selectedDate: res.attendance_summary.attendance_date,
          showLeaveForm: false,
          leaveReason: "",
          noticeMessage: "请假申请已提交，辅导老师今日点名名单将实时同步标灰。"
        });
      } catch (error) {
        if (!disposed && currentStudentId === targetStudentId) {
          patch({
            leaveReasonError: formatApiError(error, "提交请假申请失败，请稍后重试")
          });
        }
      } finally {
        if (!disposed) {
          patch({ submitting: false });
        }
      }
    },

    async cancelLeave() {
      const targetStudentId = currentStudentId;
      const leaveId = state.summary?.leave_request?.id || 0;
      if (!targetStudentId || !leaveId || state.submitting || disposed) {
        return;
      }
      patch({ submitting: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await deps.backend.cancelLeaveRequest(targetStudentId, leaveId);
        if (disposed || currentStudentId !== targetStudentId) {
          return;
        }
        patch({
          summary: res.attendance_summary,
          noticeMessage: "已取消该日期的请假申请，学员已恢复正常晚托接校状态。"
        });
      } catch (error) {
        if (!disposed && currentStudentId === targetStudentId) {
          patch({
            errorMessage: formatApiError(error, "取消请假失败，请稍后重试")
          });
        }
      } finally {
        if (!disposed) {
          patch({ submitting: false });
        }
      }
    }
  };
}
