import { ApiClient, ApiRequestError } from "../../services/api";
import { ParentAttendancePayload } from "../../types/attendance";
import {
  DailyReportRecord,
  DailyReportSummaryItem,
  ReadonlyExpiredNotice
} from "../../types/daily-report";
import { addDaysIsoDate, getTodayIsoDate } from "../../utils/date";

const QUICK_LEAVE_REASONS = [
  "今晚家庭聚餐请假一天",
  "身体略有不适在家休息",
  "今日家人提前接走"
];

const DEFAULT_REACTION_PRESETS = ["老师辛苦了", "已阅，回家配合巩固"];

function getTomorrowIsoDate(): string {
  return addDaysIsoDate(1);
}

Component({
  properties: {
    studentId: {
      type: Number,
      value: 0
    },
    initialDate: {
      type: String,
      value: ""
    },
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    loading: false,
    submitting: false,
    todayDate: getTodayIsoDate(),
    tomorrowDate: getTomorrowIsoDate(),
    selectedDate: getTodayIsoDate(),
    summary: null as ParentAttendancePayload | null,
    dailyReport: null as DailyReportRecord | null,
    recentReports: [] as DailyReportSummaryItem[],
    readonlyExpiredNotice: null as ReadonlyExpiredNotice | null,
    reactionPresets: DEFAULT_REACTION_PRESETS,
    nextDayNoteInput: "",
    noteError: "",
    feedbackNotice: "",
    feedbackError: "",
    submittingFeedback: false,
    showLeaveForm: false,
    leaveDate: getTodayIsoDate(),
    leaveMinDate: getTodayIsoDate(),
    leaveReason: "",
    leaveReasonError: "",
    quickReasons: QUICK_LEAVE_REASONS,
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    attached() {
      const today = getTodayIsoDate();
      const targetDate = this.properties.initialDate || today;
      this.setData({
        todayDate: today,
        selectedDate: targetDate,
        leaveDate: targetDate >= today ? targetDate : today
      });
      if (this.properties.studentId > 0) {
        this.loadAttendance(this.properties.studentId, targetDate);
      }
    }
  },

  observers: {
    "studentId, refreshNonce"(studentId: number) {
      if (studentId > 0) {
        this.setData({
          showLeaveForm: false,
          leaveReasonError: "",
          noticeMessage: "",
          errorMessage: ""
        });
        this.loadAttendance(studentId, this.data.selectedDate);
      }
    },
    initialDate(dateStr: string) {
      if (dateStr && dateStr !== this.data.selectedDate) {
        this.setData({ selectedDate: dateStr });
        if (this.properties.studentId > 0) {
          this.loadAttendance(this.properties.studentId, dateStr);
        }
      }
    }
  },

  methods: {
    async loadAttendance(studentId: number, dateStr?: string) {
      if (!studentId) {
        return;
      }
      this.setData({ loading: true, errorMessage: "" });
      try {
        const [summary, reportPayload] = await Promise.all([
          ApiClient.fetchParentAttendance(studentId, dateStr || undefined),
          ApiClient.fetchParentDailyReports(studentId, dateStr || undefined)
        ]);
        if (this.properties.studentId !== studentId) {
          return;
        }
        let activeReport = reportPayload.report;
        let resolvedSummary = summary;
        let resolvedDate = summary.attendance_date;
        // For expired students landing on today (with no new today report), auto-load BOTH attendance & report for their latest historical date.
        if (
          !activeReport &&
          reportPayload.readonly_expired_notice &&
          reportPayload.recent_reports.length > 0 &&
          (!dateStr || dateStr === this.data.todayDate)
        ) {
          const latestDate = reportPayload.recent_reports[0].report_date;
          const [latestSummary, latestPayload] = await Promise.all([
            ApiClient.fetchParentAttendance(studentId, latestDate),
            ApiClient.fetchParentDailyReports(studentId, latestDate)
          ]);
          if (this.properties.studentId === studentId) {
            resolvedSummary = latestSummary;
            activeReport = latestPayload.report;
            resolvedDate = latestDate;
          }
        }
        this.setData({
          summary: resolvedSummary,
          selectedDate: resolvedDate,
          dailyReport: activeReport,
          recentReports: reportPayload.recent_reports || [],
          readonlyExpiredNotice: reportPayload.readonly_expired_notice,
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
        const message =
          error instanceof ApiRequestError ? error.message : "加载学员到离校与学情日报失败，请稍后重试";
        this.setData({ errorMessage: message });
      } finally {
        this.setData({ loading: false });
      }
    },

    onPreviewReportPhoto(event: WechatMiniprogram.BaseEvent) {
      const current = String(event.currentTarget.dataset.url || "");
      const urls = (this.data.dailyReport?.photos || [])
        .map((p) => p.signed_url || "")
        .filter((u) => u.length > 0);
      if (!current || urls.length === 0) {
        return;
      }
      wx.previewImage({ current, urls });
    },

    onSelectHistoryReportDate(event: WechatMiniprogram.BaseEvent) {
      const dateStr = String(event.currentTarget.dataset.date || "");
      if (!dateStr) {
        return;
      }
      this.setData({
        selectedDate: dateStr,
        showLeaveForm: false,
        noticeMessage: "",
        errorMessage: ""
      });
      this.loadAttendance(this.properties.studentId, dateStr);
    },

    async onTapReaction(event: WechatMiniprogram.BaseEvent) {
      const reportId = this.data.dailyReport?.id;
      const reaction = String(event.currentTarget.dataset.reaction || "");
      if (!reportId || !reaction || this.data.submittingFeedback) {
        return;
      }

      this.setData({ submittingFeedback: true, noteError: "", feedbackError: "", feedbackNotice: "" });
      try {
        const res = await ApiClient.reactToDailyReport(
          this.properties.studentId,
          reportId,
          reaction
        );
        this.setData({
          dailyReport: res.report,
          feedbackNotice: `已点亮“${reaction}”，辅导老师将实时收到您的暖心反馈。`
        });
      } catch (error) {
        this.setData({
          feedbackError: error instanceof ApiRequestError ? error.message : "提交暖心反馈失败，请重试"
        });
      } finally {
        this.setData({ submittingFeedback: false });
      }
    },

    onNextDayNoteInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.setData({ nextDayNoteInput: event.detail?.value || "", noteError: "", feedbackError: "" });
    },

    async onSubmitNextDayNote() {
      const reportId = this.data.dailyReport?.id;
      if (!reportId || this.data.submittingFeedback) {
        return;
      }
      const trimmed = this.data.nextDayNoteInput.trim();
      if (trimmed.length < 2) {
        this.setData({ noteError: "明日叮嘱请至少填写 2 个字" });
        return;
      }

      this.setData({ submittingFeedback: true, noteError: "", feedbackError: "", feedbackNotice: "" });
      try {
        const res = await ApiClient.saveDailyReportNextDayNote(
          this.properties.studentId,
          reportId,
          trimmed
        );
        this.setData({
          dailyReport: res.report,
          nextDayNoteInput: res.report.next_day_note || trimmed,
          feedbackNotice: "明日叮嘱已提交，将在次日辅导老师点名与作业卡片最顶端高亮置顶。"
        });
      } catch (error) {
        this.setData({
          noteError: error instanceof ApiRequestError ? error.message : "提交明日叮嘱失败，请重试"
        });
      } finally {
        this.setData({ submittingFeedback: false });
      }
    },

    onDateChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const dateStr = event.detail?.value;
      if (!dateStr) {
        return;
      }
      this.setData({
        selectedDate: dateStr,
        leaveDate: dateStr >= this.data.todayDate ? dateStr : this.data.todayDate,
        showLeaveForm: false,
        noticeMessage: "",
        errorMessage: ""
      });
      this.loadAttendance(this.properties.studentId, dateStr);
    },

    onRefreshAttendance() {
      this.setData({ noticeMessage: "", errorMessage: "" });
      this.loadAttendance(this.properties.studentId, this.data.selectedDate);
    },

    onOpenLeaveForm() {
      const canSubmitSelected = Boolean(this.data.summary?.can_submit_leave);
      const minDate =
        this.data.selectedDate === this.data.todayDate && !canSubmitSelected
          ? this.data.tomorrowDate
          : this.data.todayDate;
      const targetDate =
        canSubmitSelected && this.data.selectedDate >= this.data.todayDate
          ? this.data.selectedDate
          : minDate;
      this.setData({
        showLeaveForm: true,
        leaveDate: targetDate,
        leaveMinDate: minDate,
        leaveReason: this.data.summary?.leave_request?.reason || "",
        leaveReasonError: "",
        noticeMessage: "",
        errorMessage: ""
      });
    },

    onCloseLeaveForm() {
      this.setData({
        showLeaveForm: false,
        leaveReasonError: ""
      });
    },

    onLeaveDateChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const dateStr = event.detail?.value;
      if (dateStr) {
        this.setData({ leaveDate: dateStr });
      }
    },

    onLeaveReasonInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.setData({
        leaveReason: event.detail?.value || "",
        leaveReasonError: ""
      });
    },

    onPickQuickReason(event: WechatMiniprogram.TouchEvent) {
      const text = String(event.currentTarget.dataset.reason || "");
      if (!text) {
        return;
      }
      this.setData({
        leaveReason: text,
        leaveReasonError: ""
      });
    },

    async onSubmitLeave() {
      if (this.data.submitting) {
        return;
      }
      const trimmed = this.data.leaveReason.trim();
      if (trimmed.length < 2) {
        this.setData({ leaveReasonError: "请至少输入 2 个字的请假原因说明" });
        return;
      }
      if (trimmed.length > 200) {
        this.setData({ leaveReasonError: "请假原因说明最多填写 200 个字符" });
        return;
      }

      this.setData({ submitting: true, leaveReasonError: "", errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.submitLeaveRequest(this.properties.studentId, {
          attendance_date: this.data.leaveDate,
          reason: trimmed
        });
        this.setData({
          summary: res.attendance_summary,
          selectedDate: res.attendance_summary.attendance_date,
          showLeaveForm: false,
          leaveReason: "",
          noticeMessage: "请假申请已提交，辅导老师今日点名名单将实时同步标灰。"
        });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "提交请假申请失败，请稍后重试";
        this.setData({ leaveReasonError: message });
      } finally {
        this.setData({ submitting: false });
      }
    },

    async onCancelLeave() {
      const leaveId = this.data.summary?.leave_request?.id;
      if (!leaveId || this.data.submitting) {
        return;
      }
      this.setData({ submitting: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.cancelLeaveRequest(this.properties.studentId, leaveId);
        this.setData({
          summary: res.attendance_summary,
          noticeMessage: "已取消该日期的请假申请，学员已恢复正常晚托接校状态。"
        });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "取消请假失败，请稍后重试";
        this.setData({ errorMessage: message });
      } finally {
        this.setData({ submitting: false });
      }
    }
  }
});
