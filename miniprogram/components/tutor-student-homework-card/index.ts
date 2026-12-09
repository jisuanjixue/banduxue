import { ApiClient, ApiRequestError } from "../../services/api";
import {
  StudentHomeworkBoardPayload,
  StudentHomeworkStatus,
  StudentHomeworkSummary,
  StudentHomeworkTaskItem
} from "../../types/homework";
import { StudentItem } from "../../types/student";
import { formatIsoDate } from "../../utils/date";

interface StudentTaskRowView extends StudentHomeworkTaskItem {
  subjectTagClass: string;
  statusTagClass: string;
  nextStatus: StudentHomeworkStatus;
  nextStatusActionLabel: string;
  liveTimerText: string;
}

const DEFAULT_SUBJECT_PRESETS = ["语文", "数学", "英语", "科学", "习惯与阅读", "其他"];
const DEFAULT_QUICK_DURATIONS = [10, 15, 20, 30, 45, 60];
const CUSTOM_ESTIMATE_PRESETS = [10, 15, 20, 30, 45];

const EMPTY_SUMMARY: StudentHomeworkSummary = {
  total_count: 0,
  completed_count: 0,
  corrected_count: 0,
  in_progress_count: 0,
  not_started_count: 0,
  exempt_count: 0,
  custom_count: 0,
  total_duration_minutes: 0,
  completion_rate_percent: 0,
  active_timer_task_key: null
};

function subjectBadgeClass(subject: string): string {
  if (subject === "数学") {
    return "tag-green";
  }
  if (subject === "语文" || subject === "英语") {
    return "tag-amber";
  }
  return "tag-gray";
}

function statusBadgeClass(item: StudentHomeworkTaskItem): string {
  if (item.exempt) {
    return "tag-gray";
  }
  if (item.status === "completed" || item.status === "corrected") {
    return "tag-green";
  }
  if (item.status === "in_progress") {
    return "tag-amber";
  }
  return "tag-gray";
}

function resolveNextStatus(status: StudentHomeworkStatus): {
  nextStatus: StudentHomeworkStatus;
  label: string;
} {
  if (status === "completed") {
    return { nextStatus: "corrected", label: "标记已订正" };
  }
  if (status === "corrected") {
    return { nextStatus: "in_progress", label: "改回进行中" };
  }
  return { nextStatus: "completed", label: "标记完成" };
}

function formatTimerClock(totalSeconds: number): string {
  const safe = Math.max(0, Math.floor(totalSeconds));
  const mins = Math.floor(safe / 60);
  const secs = safe % 60;
  const mm = mins < 10 ? `0${mins}` : String(mins);
  const ss = secs < 10 ? `0${secs}` : String(secs);
  return `${mm}:${ss}`;
}

function computeLiveSeconds(item: StudentHomeworkTaskItem, nowMs: number): number {
  if (!item.timer_running) {
    return 0;
  }
  if (item.timer_started_at) {
    const parsed = Date.parse(item.timer_started_at);
    if (!Number.isNaN(parsed)) {
      return Math.max(0, Math.floor((nowMs - parsed) / 1000));
    }
  }
  return Math.max(0, item.elapsed_seconds || 0);
}

Component({
  properties: {
    homeworkDate: {
      type: String,
      value: formatIsoDate(new Date())
    },
    syncNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    students: [] as StudentItem[],
    studentLabels: [] as string[],
    selectedStudentIndex: 0,
    selectedStudentLabel: "请选择在托学员",
    selectedStudent: null as StudentItem | null,
    summary: EMPTY_SUMMARY as StudentHomeworkSummary,
    items: [] as StudentTaskRowView[],
    quickDurationPresets: DEFAULT_QUICK_DURATIONS,
    subjectPresets: DEFAULT_SUBJECT_PRESETS,
    customMinutePresets: CUSTOM_ESTIMATE_PRESETS,
    expandedDurationKey: "",
    loading: false,
    mutating: false,
    showCustomForm: false,
    customSubject: "数学",
    customTitle: "",
    customEstimatedMinutes: 15,
    customError: "",
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    attached() {
      this.loadStudentsAndBoard();
    },
    detached() {
      this.clearStopwatchInterval();
    }
  },

  pageLifetimes: {
    hide() {
      this.clearStopwatchInterval();
    },
    show() {
      this.syncStopwatchInterval();
    }
  },

  observers: {
    syncNonce(val: number) {
      if (val > 0) {
        this.loadStudentsAndBoard(this.data.selectedStudent?.id);
      }
    }
  },

  methods: {
    clearStopwatchInterval() {
      const handle = (this as unknown as { _timerId?: number })._timerId;
      if (handle) {
        clearInterval(handle);
        (this as unknown as { _timerId?: number })._timerId = undefined;
      }
    },

    syncStopwatchInterval() {
      const hasRunning = this.data.items.some((i) => i.timer_running);
      if (!hasRunning) {
        this.clearStopwatchInterval();
        return;
      }
      if ((this as unknown as { _timerId?: number })._timerId) {
        return;
      }
      (this as unknown as { _timerId?: number })._timerId = setInterval(() => {
        const nowMs = Date.now();
        const updated = this.data.items.map((item) => {
          if (!item.timer_running) {
            return item;
          }
          const secs = computeLiveSeconds(item, nowMs);
          return { ...item, elapsed_seconds: secs, liveTimerText: formatTimerClock(secs) };
        });
        this.setData({ items: updated });
      }, 1000) as unknown as number;
    },

    async loadStudentsAndBoard(preferredStudentId?: number) {
      this.setData({ loading: true, errorMessage: "" });
      try {
        const { students } = await ApiClient.fetchTutorStudents({ lifecycle_status: "in_care" });
        const list = students || [];
        const target =
          list.find((s) => s.id === (preferredStudentId || this.data.selectedStudent?.id)) ||
          list[0] ||
          null;
        const selectedIdx = target ? Math.max(0, list.findIndex((s) => s.id === target.id)) : 0;
        const labels = list.map((s) => `${s.full_name}（${s.school_class_name}）`);

        this.setData({
          students: list,
          studentLabels: labels,
          selectedStudentIndex: selectedIdx,
          selectedStudentLabel: target ? labels[selectedIdx] || target.full_name : "暂无在托学员",
          selectedStudent: target
        });

        if (target) {
          await this.loadBoardForStudent(target.id);
        } else {
          this.clearStopwatchInterval();
          this.setData({ items: [], summary: EMPTY_SUMMARY });
        }
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "加载在托学员作业失败"
        });
      } finally {
        this.setData({ loading: false });
      }
    },

    async loadBoardForStudent(studentId: number) {
      const board = await ApiClient.fetchStudentHomework(
        studentId,
        this.data.homeworkDate || formatIsoDate(new Date())
      );
      if (this.data.selectedStudent?.id !== studentId) {
        return;
      }
      this.applyBoardPayload(board);
    },

    applyBoardPayload(board: StudentHomeworkBoardPayload) {
      const nowMs = Date.now();
      const decorated: StudentTaskRowView[] = (board.items || []).map((item) => {
        const next = resolveNextStatus(item.status);
        const liveSecs = computeLiveSeconds(item, nowMs);
        return {
          ...item,
          elapsed_seconds: liveSecs,
          subjectTagClass: subjectBadgeClass(item.subject),
          statusTagClass: statusBadgeClass(item),
          nextStatus: next.nextStatus,
          nextStatusActionLabel: next.label,
          liveTimerText: formatTimerClock(liveSecs)
        };
      });

      this.setData({
        summary: board.summary || EMPTY_SUMMARY,
        items: decorated,
        quickDurationPresets:
          board.quick_duration_presets && board.quick_duration_presets.length > 0
            ? board.quick_duration_presets
            : DEFAULT_QUICK_DURATIONS,
        subjectPresets:
          board.subject_presets && board.subject_presets.length > 0
            ? board.subject_presets
            : DEFAULT_SUBJECT_PRESETS
      });
      this.syncStopwatchInterval();
    },

    async onStudentChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      if (this.data.mutating) {
        return;
      }
      const idx = Number(event.detail?.value || 0);
      const target = this.data.students[idx];
      if (!target) {
        return;
      }
      this.setData({
        selectedStudentIndex: idx,
        selectedStudentLabel: this.data.studentLabels[idx] || target.full_name,
        selectedStudent: target,
        expandedDurationKey: "",
        showCustomForm: false,
        customError: "",
        noticeMessage: "",
        errorMessage: "",
        loading: true
      });
      try {
        await this.loadBoardForStudent(target.id);
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "加载学员作业清单失败"
        });
      } finally {
        this.setData({ loading: false });
      }
    },

    findItemByKey(key: string): StudentTaskRowView | undefined {
      return this.data.items.find((item) => item.task_key === key);
    },

    buildTaskRef(item: StudentTaskRowView): {
      homework_date: string;
      task_id?: number;
      homework_item_id?: number;
    } {
      const ref: {
        homework_date: string;
        task_id?: number;
        homework_item_id?: number;
      } = {
        homework_date: this.data.homeworkDate || formatIsoDate(new Date())
      };
      if (item.task_id) {
        ref.task_id = item.task_id;
      } else if (item.homework_item_id) {
        ref.homework_item_id = item.homework_item_id;
      }
      return ref;
    },

    async onCycleTaskStatus(event: WechatMiniprogram.BaseEvent) {
      const student = this.data.selectedStudent;
      const item = this.findItemByKey(String(event.currentTarget.dataset.key || ""));
      if (!student || !item || this.data.mutating) {
        return;
      }

      this.setData({ mutating: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.updateStudentHomeworkProgress(student.id, {
          ...this.buildTaskRef(item),
          status: item.nextStatus
        });
        this.applyBoardPayload(res);
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "更新完成状态失败"
        });
      } finally {
        this.setData({ mutating: false });
      }
    },

    async onQuickDurationTap(event: WechatMiniprogram.BaseEvent) {
      const student = this.data.selectedStudent;
      const item = this.findItemByKey(String(event.currentTarget.dataset.key || ""));
      const minutes = Number(event.currentTarget.dataset.minutes || 0);
      if (!student || !item || !minutes || this.data.mutating) {
        return;
      }

      this.setData({ mutating: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.updateStudentHomeworkProgress(student.id, {
          ...this.buildTaskRef(item),
          duration_minutes: minutes
        });
        this.applyBoardPayload(res);
        this.setData({
          expandedDurationKey: "",
          noticeMessage: `已记录【${item.subject}】耗时 ${minutes} 分钟。`
        });
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "记录耗时失败"
        });
      } finally {
        this.setData({ mutating: false });
      }
    },

    onToggleMoreDurations(event: WechatMiniprogram.BaseEvent) {
      const key = String(event.currentTarget.dataset.key || "");
      this.setData({
        expandedDurationKey: this.data.expandedDurationKey === key ? "" : key
      });
    },

    async onToggleStopwatch(event: WechatMiniprogram.BaseEvent) {
      const student = this.data.selectedStudent;
      const item = this.findItemByKey(String(event.currentTarget.dataset.key || ""));
      if (!student || !item || this.data.mutating) {
        return;
      }

      this.setData({ mutating: true, errorMessage: "", noticeMessage: "" });
      try {
        if (item.timer_running) {
          const res = await ApiClient.stopStudentHomeworkTimer(student.id, {
            ...this.buildTaskRef(item)
          });
          this.applyBoardPayload(res);
          this.setData({
            noticeMessage: `秒表已停止，本次计入 ${res.added_minutes} 分钟（累计 ${res.task.duration_minutes} 分钟）。`
          });
        } else {
          const res = await ApiClient.startStudentHomeworkTimer(student.id, {
            ...this.buildTaskRef(item)
          });
          this.applyBoardPayload(res);
          this.setData({
            noticeMessage: `已开始【${item.subject}】秒表计时。`
          });
        }
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "秒表操作失败"
        });
      } finally {
        this.setData({ mutating: false });
      }
    },

    async onToggleExempt(event: WechatMiniprogram.BaseEvent) {
      const student = this.data.selectedStudent;
      const item = this.findItemByKey(String(event.currentTarget.dataset.key || ""));
      if (!student || !item || item.task_kind !== "shared" || this.data.mutating) {
        return;
      }

      const nextExempt = !item.exempt;
      this.setData({ mutating: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.updateStudentHomeworkProgress(student.id, {
          ...this.buildTaskRef(item),
          exempt: nextExempt
        });
        this.applyBoardPayload(res);
        this.setData({
          noticeMessage: nextExempt
            ? `已为 ${student.full_name} 标记“今日免做”，不影响同日校班级其他学员。`
            : `已恢复 ${student.full_name} 的该项学校作业辅导。`
        });
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "切换免做状态失败"
        });
      } finally {
        this.setData({ mutating: false });
      }
    },

    onDeleteCustomTask(event: WechatMiniprogram.BaseEvent) {
      const student = this.data.selectedStudent;
      const item = this.findItemByKey(String(event.currentTarget.dataset.key || ""));
      if (!student || !item || !item.task_id || item.task_kind !== "custom" || this.data.mutating) {
        return;
      }

      wx.showModal({
        title: "确认移除个性化加餐任务？",
        content: `将从 ${student.full_name} 今日清单中移除“${item.title}”。`,
        confirmText: "确认移除",
        confirmColor: "#C83E37",
        success: async (modalRes) => {
          if (!modalRes.confirm || !item.task_id) {
            return;
          }
          this.setData({ mutating: true, errorMessage: "", noticeMessage: "" });
          try {
            const res = await ApiClient.deleteStudentCustomTask(student.id, item.task_id);
            this.applyBoardPayload(res);
            this.setData({ noticeMessage: "已移除该个性化加餐任务。" });
          } catch (error) {
            this.setData({
              errorMessage: error instanceof ApiRequestError ? error.message : "移除加餐任务失败"
            });
          } finally {
            this.setData({ mutating: false });
          }
        }
      });
    },

    onToggleCustomForm() {
      this.setData({
        showCustomForm: !this.data.showCustomForm,
        customError: "",
        noticeMessage: ""
      });
    },

    onCustomSubjectSelect(event: WechatMiniprogram.BaseEvent) {
      const subject = String(event.currentTarget.dataset.subject || "数学");
      this.setData({ customSubject: subject, customError: "" });
    },

    onCustomTitleInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.setData({ customTitle: event.detail?.value || "", customError: "" });
    },

    onCustomMinutesSelect(event: WechatMiniprogram.BaseEvent) {
      const minutes = Number(event.currentTarget.dataset.minutes || 15);
      this.setData({ customEstimatedMinutes: minutes });
    },

    async onSubmitCustomTask() {
      const student = this.data.selectedStudent;
      if (!student || this.data.mutating) {
        return;
      }

      const title = this.data.customTitle.trim();
      if (!title) {
        this.setData({ customError: "请输入个性化加餐任务内容" });
        return;
      }

      this.setData({ mutating: true, customError: "", errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.createStudentCustomTask(student.id, {
          homework_date: this.data.homeworkDate || formatIsoDate(new Date()),
          subject: this.data.customSubject,
          title,
          estimated_minutes: this.data.customEstimatedMinutes
        });
        this.applyBoardPayload(res);
        this.setData({
          customTitle: "",
          showCustomForm: false,
          noticeMessage: `已为 ${student.full_name} 添加个性化加餐任务。`
        });
      } catch (error) {
        this.setData({
          customError: error instanceof ApiRequestError ? error.message : "保存加餐任务失败"
        });
      } finally {
        this.setData({ mutating: false });
      }
    }
  }
});
