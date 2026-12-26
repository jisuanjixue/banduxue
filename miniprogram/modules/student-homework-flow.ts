// Deep headless module for the Tutor Student Homework Board card (学员个性化作业卡).
// Fixes stale-student/stale-date concurrency hazards across all mutations, deduplicates
// card vs action-sheet task actions, and encapsulates the live 1-second stopwatch lifecycle
// over narrow Backend / Device / Feedback / Host seams.

import { WechatDevicePort } from "../adapters/wechat-device";
import { ApiRequestError } from "../services/http";
import { PinnedNextDayNote } from "../types/daily-report";
import {
  StudentHomeworkActionPayload,
  StudentHomeworkBoardPayload,
  StudentHomeworkStatus,
  StudentHomeworkStopTimerPayload,
  StudentHomeworkSummary,
  StudentHomeworkTaskItem
} from "../types/homework";
import { StudentItem, TutorStudentsPayload } from "../types/student";
import { formatIsoDate } from "../utils/date";
import { FeedbackGateway } from "../utils/feedback";
import {
  CUSTOM_ESTIMATE_PRESETS,
  DEFAULT_SUBJECT_PRESETS,
  subjectBadgeClass
} from "../utils/homework";
import { formatApiError, RequestGuard, ScopedAsyncController } from "../utils/request-guard";

type TimerHandle = ReturnType<typeof setInterval>;

export interface StudentTaskRowView extends StudentHomeworkTaskItem {
  subjectTagClass: string;
  statusTagClass: string;
  liveTimerText: string;
}

export const DEFAULT_QUICK_DURATIONS = [10, 15, 20, 30, 45, 60];

export const DEFAULT_STUDENT_HOMEWORK_STATUS_OPTIONS: Array<{
  key: StudentHomeworkStatus;
  label: string;
}> = [
  { key: "not_started", label: "未开始" },
  { key: "in_progress", label: "进行中" },
  { key: "completed", label: "已完成" },
  { key: "corrected", label: "已订正" }
];

export const EMPTY_STUDENT_HOMEWORK_SUMMARY: StudentHomeworkSummary = {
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

// 1:1 view projection for components/tutor-student-homework-card/index.wxml bindings.
export interface StudentHomeworkViewState {
  students: StudentItem[];
  studentLabels: string[];
  selectedStudentIndex: number;
  selectedStudentLabel: string;
  selectedStudent: StudentItem | null;
  pinnedNextDayNote: PinnedNextDayNote | null;
  summary: StudentHomeworkSummary;
  items: StudentTaskRowView[];
  quickDurationPresets: number[];
  subjectPresets: string[];
  statusOptions: Array<{ key: StudentHomeworkStatus; label: string }>;
  customMinutePresets: number[];
  expandedDurationKey: string;
  taskSheetVisible: boolean;
  activeSheetTaskKey: string;
  activeSheetTask: StudentTaskRowView | null;
  loading: boolean;
  mutating: boolean;
  showCustomForm: boolean;
  customSubject: string;
  customTitle: string;
  customEstimatedMinutes: number;
  customError: string;
  noticeMessage: string;
  errorMessage: string;
}

export interface StudentHomeworkContextInput {
  homeworkDate: string;
  syncNonce: number;
}

export interface StudentHomeworkTaskRef {
  homework_date: string;
  task_id?: number;
  homework_item_id?: number;
}

// Remote-but-owned Seam: 8 Rails 8 Student Homework & Next-Day Note endpoints.
export interface StudentHomeworkBackendPort {
  fetchTutorStudents(filters?: { lifecycle_status?: "in_care" }): Promise<TutorStudentsPayload>;
  fetchStudentHomework(studentId: number, date?: string): Promise<StudentHomeworkBoardPayload>;
  updateProgress(
    studentId: number,
    payload: StudentHomeworkTaskRef & {
      status?: StudentHomeworkStatus;
      duration_minutes?: number;
      exempt?: boolean;
    }
  ): Promise<StudentHomeworkActionPayload>;
  startTimer(
    studentId: number,
    payload: StudentHomeworkTaskRef
  ): Promise<StudentHomeworkActionPayload>;
  stopTimer(
    studentId: number,
    payload: StudentHomeworkTaskRef & { mark_completed?: boolean }
  ): Promise<StudentHomeworkStopTimerPayload>;
  createCustomTask(
    studentId: number,
    payload: {
      homework_date: string;
      subject: string;
      title: string;
      estimated_minutes: number;
    }
  ): Promise<StudentHomeworkActionPayload>;
  deleteCustomTask(studentId: number, taskId: number): Promise<StudentHomeworkBoardPayload>;
  acknowledgeNextDayNote(reportId: number): Promise<{ pinned_next_day_note: PinnedNextDayNote }>;
}

// Narrow Device & Feedback seams.
export type StudentHomeworkDevicePort = Pick<WechatDevicePort, "chooseAction">;
export type StudentHomeworkFeedbackPort = Pick<FeedbackGateway, "showConfirm">;

export interface StudentHomeworkHost {
  render(patch: Partial<StudentHomeworkViewState>): void;
}

export interface StudentHomeworkFlowOptions {
  now?: () => Date;
  timers?: {
    setInterval: (fn: () => void, ms: number) => TimerHandle;
    clearInterval: (handle: TimerHandle) => void;
  };
}

export interface StudentHomeworkFlow {
  getState(): Readonly<StudentHomeworkViewState>;
  bootstrap(context?: Partial<StudentHomeworkContextInput>): Promise<void>;
  syncContext(context: StudentHomeworkContextInput): Promise<void>;
  selectStudentByIndex(index: number): Promise<void>;
  cycleTaskStatus(taskKey: string): Promise<void>;
  pickTaskStatus(taskKey: string): Promise<void>;
  setTaskStatus(taskKey: string, status: StudentHomeworkStatus): Promise<void>;
  setTaskDuration(taskKey: string, minutes: number): Promise<void>;
  toggleMoreDurations(taskKey: string): void;
  toggleStopwatch(taskKey: string): Promise<void>;
  toggleExempt(taskKey: string): Promise<void>;
  deleteCustomTask(taskKey: string): Promise<void>;
  openTaskSheet(taskKey: string): void;
  closeTaskSheet(): void;
  toggleCustomForm(): void;
  setCustomSubject(subject: string): void;
  setCustomTitle(title: string): void;
  setCustomEstimatedMinutes(minutes: number): void;
  submitCustomTask(): Promise<void>;
  acknowledgePinnedNote(): Promise<void>;
  pauseStopwatch(): void;
  resumeStopwatch(): void;
  dispose(): void;
}

// --- Private Functional Core ---

// Mutually exclusive phase prevents double-taps & stale context races during native prompts.
type ActivityPhase = "idle" | "prompting" | "mutating";

interface StudentHomeworkCoreState {
  students: StudentItem[];
  studentLabels: string[];
  selectedStudentIndex: number;
  selectedStudentLabel: string;
  selectedStudent: StudentItem | null;
  pinnedNextDayNote: PinnedNextDayNote | null;
  summary: StudentHomeworkSummary;
  items: StudentTaskRowView[];
  quickDurationPresets: number[];
  subjectPresets: string[];
  statusOptions: Array<{ key: StudentHomeworkStatus; label: string }>;
  expandedDurationKey: string;
  taskSheetVisible: boolean;
  activeSheetTaskKey: string;
  activeSheetTask: StudentTaskRowView | null;
  loading: boolean;
  phase: ActivityPhase;
  showCustomForm: boolean;
  customSubject: string;
  customTitle: string;
  customEstimatedMinutes: number;
  customError: string;
  noticeMessage: string;
  errorMessage: string;
}

const VIEW_STATE_KEYS: ReadonlyArray<keyof StudentHomeworkViewState> = [
  "students",
  "studentLabels",
  "selectedStudentIndex",
  "selectedStudentLabel",
  "selectedStudent",
  "pinnedNextDayNote",
  "summary",
  "items",
  "quickDurationPresets",
  "subjectPresets",
  "statusOptions",
  "customMinutePresets",
  "expandedDurationKey",
  "taskSheetVisible",
  "activeSheetTaskKey",
  "activeSheetTask",
  "loading",
  "mutating",
  "showCustomForm",
  "customSubject",
  "customTitle",
  "customEstimatedMinutes",
  "customError",
  "noticeMessage",
  "errorMessage"
];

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

function createInitialCoreState(): StudentHomeworkCoreState {
  return {
    students: [],
    studentLabels: [],
    selectedStudentIndex: 0,
    selectedStudentLabel: "请选择在托学员",
    selectedStudent: null,
    pinnedNextDayNote: null,
    summary: EMPTY_STUDENT_HOMEWORK_SUMMARY,
    items: [],
    quickDurationPresets: DEFAULT_QUICK_DURATIONS,
    subjectPresets: DEFAULT_SUBJECT_PRESETS,
    statusOptions: DEFAULT_STUDENT_HOMEWORK_STATUS_OPTIONS,
    expandedDurationKey: "",
    taskSheetVisible: false,
    activeSheetTaskKey: "",
    activeSheetTask: null,
    loading: false,
    phase: "idle",
    showCustomForm: false,
    customSubject: "数学",
    customTitle: "",
    customEstimatedMinutes: 15,
    customError: "",
    noticeMessage: "",
    errorMessage: ""
  };
}

function projectView(core: StudentHomeworkCoreState): StudentHomeworkViewState {
  return {
    students: core.students,
    studentLabels: core.studentLabels,
    selectedStudentIndex: core.selectedStudentIndex,
    selectedStudentLabel: core.selectedStudentLabel,
    selectedStudent: core.selectedStudent,
    pinnedNextDayNote: core.pinnedNextDayNote,
    summary: core.summary,
    items: core.items,
    quickDurationPresets: core.quickDurationPresets,
    subjectPresets: core.subjectPresets,
    statusOptions: core.statusOptions,
    customMinutePresets: CUSTOM_ESTIMATE_PRESETS,
    expandedDurationKey: core.expandedDurationKey,
    taskSheetVisible: core.taskSheetVisible,
    activeSheetTaskKey: core.activeSheetTaskKey,
    activeSheetTask: core.activeSheetTask,
    loading: core.loading,
    mutating: core.phase === "mutating",
    showCustomForm: core.showCustomForm,
    customSubject: core.customSubject,
    customTitle: core.customTitle,
    customEstimatedMinutes: core.customEstimatedMinutes,
    customError: core.customError,
    noticeMessage: core.noticeMessage,
    errorMessage: core.errorMessage
  };
}

function diffView(
  prev: StudentHomeworkViewState,
  next: StudentHomeworkViewState
): Partial<StudentHomeworkViewState> {
  const patch: Partial<StudentHomeworkViewState> = {};
  for (const key of VIEW_STATE_KEYS) {
    if (!Object.is(prev[key], next[key])) {
      (patch as Record<string, unknown>)[key] = next[key];
    }
  }
  return patch;
}

function reconcileBoardPayload(
  core: StudentHomeworkCoreState,
  board: StudentHomeworkBoardPayload,
  nowMs: number
): StudentHomeworkCoreState {
  const decorated: StudentTaskRowView[] = (board.items || []).map((item) => {
    const liveSecs = computeLiveSeconds(item, nowMs);
    return {
      ...item,
      elapsed_seconds: liveSecs,
      subjectTagClass: subjectBadgeClass(item.subject),
      statusTagClass: statusBadgeClass(item),
      liveTimerText: formatTimerClock(liveSecs)
    };
  });

  const nextActiveTask = core.activeSheetTaskKey
    ? decorated.find((item) => item.task_key === core.activeSheetTaskKey) || null
    : null;

  return {
    ...core,
    pinnedNextDayNote: board.pinned_next_day_note || null,
    summary: board.summary || EMPTY_STUDENT_HOMEWORK_SUMMARY,
    items: decorated,
    activeSheetTask: nextActiveTask,
    activeSheetTaskKey: nextActiveTask ? nextActiveTask.task_key : "",
    taskSheetVisible: nextActiveTask ? core.taskSheetVisible : false,
    quickDurationPresets:
      board.quick_duration_presets && board.quick_duration_presets.length > 0
        ? board.quick_duration_presets
        : DEFAULT_QUICK_DURATIONS,
    subjectPresets:
      board.subject_presets && board.subject_presets.length > 0
        ? board.subject_presets
        : DEFAULT_SUBJECT_PRESETS,
    statusOptions:
      board.status_options && board.status_options.length > 0
        ? board.status_options
        : DEFAULT_STUDENT_HOMEWORK_STATUS_OPTIONS
  };
}

// --- Imperative Shell ---

export function createStudentHomeworkFlow(
  ports: {
    backend: StudentHomeworkBackendPort;
    device: StudentHomeworkDevicePort;
    feedback: StudentHomeworkFeedbackPort;
  },
  host: StudentHomeworkHost,
  options?: StudentHomeworkFlowOptions
): StudentHomeworkFlow {
  const now = options?.now ?? (() => new Date());
  const timerApi = options?.timers ?? {
    setInterval: (fn: () => void, ms: number) => setInterval(fn, ms),
    clearInterval: (handle: TimerHandle) => clearInterval(handle)
  };

  const bootstrapGuard = new RequestGuard();
  const boardController = new ScopedAsyncController();

  let disposed = false;
  let stopwatchPaused = false;
  let stopwatchHandle: TimerHandle | null = null;
  let homeworkDateProp = "";
  let lastSyncNonce = 0;

  let core = createInitialCoreState();
  let view = projectView(core);

  // 读取最新 core 状态，供跨 commit()/await 后安全读取阶段，避免 TypeScript 沿用前置守卫对 core.phase 的 "idle" 窄化
  function getCore(): StudentHomeworkCoreState {
    return core;
  }

  function commit(nextCore: StudentHomeworkCoreState): void {
    core = nextCore;
    const nextView = projectView(nextCore);
    const patch = diffView(view, nextView);
    view = nextView;
    if (!disposed && Object.keys(patch).length > 0) {
      host.render(patch);
    }
  }

  function effectiveDate(): string {
    return homeworkDateProp || formatIsoDate(now());
  }

  function boardContextKey(): string {
    return !disposed && core.selectedStudent ? `${core.selectedStudent.id}:${effectiveDate()}` : "";
  }

  function clearStopwatchInterval(): void {
    if (stopwatchHandle !== null) {
      timerApi.clearInterval(stopwatchHandle);
      stopwatchHandle = null;
    }
  }

  function syncStopwatchInterval(): void {
    if (disposed || stopwatchPaused) {
      clearStopwatchInterval();
      return;
    }
    const hasRunning = core.items.some((item) => item.timer_running);
    if (!hasRunning) {
      clearStopwatchInterval();
      return;
    }
    if (stopwatchHandle !== null) {
      return;
    }
    stopwatchHandle = timerApi.setInterval(() => {
      if (disposed || stopwatchPaused) {
        clearStopwatchInterval();
        return;
      }
      const nowMs = now().getTime();
      let changed = false;
      const updated = core.items.map((item) => {
        if (!item.timer_running) {
          return item;
        }
        const secs = computeLiveSeconds(item, nowMs);
        const text = formatTimerClock(secs);
        if (secs === item.elapsed_seconds && text === item.liveTimerText) {
          return item;
        }
        changed = true;
        return { ...item, elapsed_seconds: secs, liveTimerText: text };
      });
      if (changed) {
        commit({ ...core, items: updated });
      }
    }, 1000);
  }

  function findTaskByKey(taskKey: string): StudentTaskRowView | undefined {
    return core.items.find((item) => item.task_key === taskKey);
  }

  function buildTaskRef(item: StudentTaskRowView): StudentHomeworkTaskRef {
    const ref: StudentHomeworkTaskRef = { homework_date: effectiveDate() };
    if (item.task_id) {
      ref.task_id = item.task_id;
    } else if (item.homework_item_id) {
      ref.homework_item_id = item.homework_item_id;
    }
    return ref;
  }

  async function loadBoardForStudent(
    studentId: number,
    options?: { manageLoading?: boolean }
  ): Promise<void> {
    if (!studentId || disposed) {
      return;
    }
    const manageLoading = Boolean(options?.manageLoading);
    await boardController.run({
      getContextKey: boardContextKey,
      onStart: () => {
        if (manageLoading) {
          commit({ ...core, loading: true, errorMessage: "" });
        }
      },
      task: () => ports.backend.fetchStudentHomework(studentId, effectiveDate()),
      onSuccess: (board) => {
        commit(reconcileBoardPayload(core, board, now().getTime()));
        syncStopwatchInterval();
      },
      onError: (error) => {
        if (manageLoading) {
          commit({
            ...core,
            errorMessage: formatApiError(error, "加载学员作业清单失败")
          });
        } else {
          throw error;
        }
      },
      onFinally: () => {
        if (manageLoading && core.loading) {
          commit({ ...core, loading: false });
        }
      }
    });
  }

  async function loadStudentsAndBoard(preferredStudentId?: number): Promise<void> {
    if (disposed) {
      return;
    }
    const token = bootstrapGuard.next();
    commit({ ...core, loading: true, errorMessage: "" });

    try {
      const { students } = await ports.backend.fetchTutorStudents({ lifecycle_status: "in_care" });
      if (disposed || !bootstrapGuard.isCurrent(token)) {
        return;
      }
      const list = students || [];
      const target =
        list.find((s) => s.id === (preferredStudentId || core.selectedStudent?.id)) ||
        list[0] ||
        null;
      const selectedIdx = target ? Math.max(0, list.findIndex((s) => s.id === target.id)) : 0;
      const labels = list.map((s) => `${s.full_name}（${s.school_class_name}）`);

      commit({
        ...core,
        students: list,
        studentLabels: labels,
        selectedStudentIndex: selectedIdx,
        selectedStudentLabel: target ? labels[selectedIdx] || target.full_name : "暂无在托学员",
        selectedStudent: target
      });

      if (target) {
        await boardController.run({
          getContextKey: boardContextKey,
          task: () => ports.backend.fetchStudentHomework(target.id, effectiveDate()),
          onSuccess: (board) => {
            commit(reconcileBoardPayload(core, board, now().getTime()));
            syncStopwatchInterval();
          },
          onError: (error) => {
            commit({
              ...core,
              errorMessage: formatApiError(error, "加载在托学员作业失败")
            });
          }
        });
      } else {
        boardController.dispose();
        clearStopwatchInterval();
        commit({
          ...core,
          items: [],
          summary: EMPTY_STUDENT_HOMEWORK_SUMMARY,
          pinnedNextDayNote: null
        });
      }
    } catch (error) {
      if (disposed || !bootstrapGuard.isCurrent(token)) {
        return;
      }
      commit({
        ...core,
        errorMessage: formatApiError(error, "加载在托学员作业失败")
      });
    } finally {
      if (!disposed && bootstrapGuard.isCurrent(token) && core.loading) {
        commit({ ...core, loading: false });
      }
    }
  }

  // Context-guarded board mutation: discards stale responses if student or date switched mid-flight.
  async function runBoardMutation<T extends StudentHomeworkBoardPayload>(
    action: () => Promise<T>,
    fallbackError: string,
    onSuccess?: (res: T) => void
  ): Promise<void> {
    if (disposed || core.phase !== "idle" || !boardContextKey()) {
      return;
    }
    await boardController.run({
      getContextKey: boardContextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "mutating",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: action,
      onSuccess: (res) => {
        commit(reconcileBoardPayload(core, res, now().getTime()));
        syncStopwatchInterval();
        onSuccess?.(res);
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, fallbackError)
        });
      },
      onFinally: () => {
        if (core.phase === "mutating") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function bootstrap(initialContext?: Partial<StudentHomeworkContextInput>): Promise<void> {
    if (initialContext?.homeworkDate !== undefined) {
      homeworkDateProp = initialContext.homeworkDate;
    }
    if (initialContext?.syncNonce !== undefined) {
      lastSyncNonce = initialContext.syncNonce;
    }
    await loadStudentsAndBoard();
  }

  async function syncContext(nextContext: StudentHomeworkContextInput): Promise<void> {
    if (disposed) {
      return;
    }
    const prevDate = homeworkDateProp;
    const prevNonce = lastSyncNonce;
    homeworkDateProp = String(nextContext.homeworkDate || "");
    lastSyncNonce = Number(nextContext.syncNonce || 0);

    const nonceChanged = lastSyncNonce > 0 && lastSyncNonce !== prevNonce;
    const dateChanged = Boolean(homeworkDateProp) && homeworkDateProp !== prevDate && Boolean(core.selectedStudent);
    if (nonceChanged || dateChanged) {
      await loadStudentsAndBoard(core.selectedStudent?.id);
    }
  }

  async function selectStudentByIndex(index: number): Promise<void> {
    if (disposed || core.phase !== "idle") {
      return;
    }
    const target = core.students[index];
    if (!target) {
      return;
    }
    clearStopwatchInterval();
    boardController.dispose();
    commit({
      ...core,
      selectedStudentIndex: index,
      selectedStudentLabel: core.studentLabels[index] || target.full_name,
      selectedStudent: target,
      pinnedNextDayNote: null,
      expandedDurationKey: "",
      taskSheetVisible: false,
      activeSheetTaskKey: "",
      activeSheetTask: null,
      showCustomForm: false,
      customError: "",
      noticeMessage: "",
      errorMessage: ""
    });
    await loadBoardForStudent(target.id, { manageLoading: true });
  }

  async function cycleTaskStatus(taskKey: string): Promise<void> {
    const student = core.selectedStudent;
    const item = findTaskByKey(taskKey);
    if (!student || !item) {
      return;
    }
    await runBoardMutation(
      () =>
        ports.backend.updateProgress(student.id, {
          ...buildTaskRef(item),
          status: item.next_status
        }),
      "更新完成状态失败"
    );
  }

  async function pickTaskStatus(taskKey: string): Promise<void> {
    const student = core.selectedStudent;
    const item = findTaskByKey(taskKey);
    const expectedKey = boardContextKey();
    if (!student || !item || item.exempt || core.phase !== "idle" || !expectedKey) {
      return;
    }

    commit({ ...core, phase: "prompting" });
    const choice = await ports.device.chooseAction(core.statusOptions);
    // 通过 getCore() 读取操作菜单返回后的最新状态，仅在仍处于 prompting 阶段时恢复 idle
    const latestAfterPrompt = getCore();
    if (latestAfterPrompt.phase === "prompting") {
      commit({ ...latestAfterPrompt, phase: "idle" });
    }
    if (
      choice.status !== "selected" ||
      choice.item.key === item.status ||
      boardContextKey() !== expectedKey
    ) {
      return;
    }
    await runBoardMutation(
      () =>
        ports.backend.updateProgress(student.id, {
          ...buildTaskRef(item),
          status: choice.item.key
        }),
      "切换完成状态失败"
    );
  }

  async function setTaskStatus(taskKey: string, status: StudentHomeworkStatus): Promise<void> {
    const student = core.selectedStudent;
    const item = findTaskByKey(taskKey);
    if (core.taskSheetVisible) {
      commit({ ...core, taskSheetVisible: false });
    }
    if (!student || !item || item.exempt || !status || status === item.status) {
      return;
    }
    await runBoardMutation(
      () =>
        ports.backend.updateProgress(student.id, {
          ...buildTaskRef(item),
          status
        }),
      "切换完成状态失败"
    );
  }

  async function setTaskDuration(taskKey: string, minutes: number): Promise<void> {
    const student = core.selectedStudent;
    const item = findTaskByKey(taskKey);
    if (core.taskSheetVisible) {
      commit({ ...core, taskSheetVisible: false });
    }
    if (!student || !item || item.exempt || !minutes) {
      return;
    }
    await runBoardMutation(
      () =>
        ports.backend.updateProgress(student.id, {
          ...buildTaskRef(item),
          duration_minutes: minutes
        }),
      "记录耗时失败",
      () => {
        commit({
          ...core,
          expandedDurationKey: "",
          noticeMessage: `已记录【${item.subject}】耗时 ${minutes} 分钟。`
        });
      }
    );
  }

  function toggleMoreDurations(taskKey: string): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      expandedDurationKey: core.expandedDurationKey === taskKey ? "" : taskKey
    });
  }

  async function toggleStopwatch(taskKey: string): Promise<void> {
    const student = core.selectedStudent;
    const item = findTaskByKey(taskKey);
    if (!student || !item) {
      return;
    }

    if (item.timer_running) {
      await runBoardMutation(
        () =>
          ports.backend.stopTimer(student.id, {
            ...buildTaskRef(item),
            mark_completed: true
          }),
        "停止秒表失败",
        (res) => {
          commit({
            ...core,
            noticeMessage: `已完成停止，本次计入 ${res.added_minutes} 分钟（累计 ${res.task.duration_minutes} 分钟）。`
          });
        }
      );
    } else {
      await runBoardMutation(
        () => ports.backend.startTimer(student.id, { ...buildTaskRef(item) }),
        "开始秒表计时失败",
        () => {
          commit({
            ...core,
            noticeMessage: `已开始【${item.subject}】秒表计时。`
          });
        }
      );
    }
  }

  async function toggleExempt(taskKey: string): Promise<void> {
    const student = core.selectedStudent;
    const item = findTaskByKey(taskKey);
    if (core.taskSheetVisible) {
      commit({ ...core, taskSheetVisible: false });
    }
    if (!student || !item || item.task_kind !== "shared") {
      return;
    }
    const nextExempt = !item.exempt;
    await runBoardMutation(
      () =>
        ports.backend.updateProgress(student.id, {
          ...buildTaskRef(item),
          exempt: nextExempt
        }),
      "切换免做状态失败",
      () => {
        commit({
          ...core,
          noticeMessage: nextExempt
            ? `已为 ${student.full_name} 标记“今日免做”，不影响同日校班级其他学员。`
            : `已恢复 ${student.full_name} 的该项学校作业辅导。`
        });
      }
    );
  }

  async function deleteCustomTask(taskKey: string): Promise<void> {
    const student = core.selectedStudent;
    const item = findTaskByKey(taskKey);
    const expectedKey = boardContextKey();
    if (core.taskSheetVisible) {
      commit({ ...core, taskSheetVisible: false });
    }
    if (!student || !item || !item.task_id || item.task_kind !== "custom" || core.phase !== "idle" || !expectedKey) {
      return;
    }

    commit({ ...core, phase: "prompting" });
    const confirmed = await ports.feedback.showConfirm({
      title: "确认移除个性化加餐任务？",
      content: `将从 ${student.full_name} 今日清单中移除“${item.title}”。`,
      confirmText: "确认移除",
      destructive: true
    });
    // 通过 getCore() 读取确认框返回后的最新状态，仅在仍处于 prompting 阶段时恢复 idle
    const latestAfterConfirm = getCore();
    if (latestAfterConfirm.phase === "prompting") {
      commit({ ...latestAfterConfirm, phase: "idle" });
    }
    if (!confirmed || boardContextKey() !== expectedKey) {
      return;
    }

    const taskId = item.task_id;
    await runBoardMutation(
      () => ports.backend.deleteCustomTask(student.id, taskId),
      "移除加餐任务失败",
      () => {
        commit({ ...core, noticeMessage: "已移除该个性化加餐任务。" });
      }
    );
  }

  function openTaskSheet(taskKey: string): void {
    if (disposed) {
      return;
    }
    const item = findTaskByKey(taskKey) || null;
    if (!item) {
      return;
    }
    commit({
      ...core,
      activeSheetTaskKey: item.task_key,
      activeSheetTask: item,
      taskSheetVisible: true
    });
  }

  function closeTaskSheet(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, taskSheetVisible: false });
  }

  function toggleCustomForm(): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      showCustomForm: !core.showCustomForm,
      customError: "",
      noticeMessage: ""
    });
  }

  function setCustomSubject(subject: string): void {
    if (disposed) {
      return;
    }
    commit({ ...core, customSubject: subject || "数学", customError: "" });
  }

  function setCustomTitle(title: string): void {
    if (disposed) {
      return;
    }
    commit({ ...core, customTitle: title, customError: "" });
  }

  function setCustomEstimatedMinutes(minutes: number): void {
    if (disposed) {
      return;
    }
    commit({ ...core, customEstimatedMinutes: minutes || 15 });
  }

  async function submitCustomTask(): Promise<void> {
    const student = core.selectedStudent;
    if (!student || core.phase !== "idle" || !boardContextKey()) {
      return;
    }
    const title = core.customTitle.trim();
    if (!title) {
      commit({ ...core, customError: "请输入个性化加餐任务内容" });
      return;
    }

    await boardController.run({
      getContextKey: boardContextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "mutating",
          customError: "",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () =>
        ports.backend.createCustomTask(student.id, {
          homework_date: effectiveDate(),
          subject: core.customSubject,
          title,
          estimated_minutes: core.customEstimatedMinutes
        }),
      onSuccess: (res) => {
        commit({
          ...reconcileBoardPayload(core, res, now().getTime()),
          customTitle: "",
          showCustomForm: false,
          noticeMessage: `已为 ${student.full_name} 添加个性化加餐任务。`
        });
        syncStopwatchInterval();
      },
      onError: (error) => {
        commit({
          ...core,
          customError: error instanceof ApiRequestError ? error.message : "保存加餐任务失败"
        });
      },
      onFinally: () => {
        if (core.phase === "mutating") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function acknowledgePinnedNote(): Promise<void> {
    const reportId = core.pinnedNextDayNote?.daily_report_id;
    if (!reportId || core.phase !== "idle" || !boardContextKey()) {
      return;
    }
    await boardController.run({
      getContextKey: boardContextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "mutating",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () => ports.backend.acknowledgeNextDayNote(reportId),
      onSuccess: (res) => {
        commit({
          ...core,
          pinnedNextDayNote: res.pinned_next_day_note,
          noticeMessage: "已标记该条家长“明日叮嘱”为已知悉。"
        });
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "标记已知悉失败")
        });
      },
      onFinally: () => {
        if (core.phase === "mutating") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  function pauseStopwatch(): void {
    stopwatchPaused = true;
    clearStopwatchInterval();
  }

  function resumeStopwatch(): void {
    stopwatchPaused = false;
    syncStopwatchInterval();
  }

  function dispose(): void {
    disposed = true;
    clearStopwatchInterval();
    bootstrapGuard.invalidate();
    boardController.dispose();
  }

  return {
    getState: () => view,
    bootstrap,
    syncContext,
    selectStudentByIndex,
    cycleTaskStatus,
    pickTaskStatus,
    setTaskStatus,
    setTaskDuration,
    toggleMoreDurations,
    toggleStopwatch,
    toggleExempt,
    deleteCustomTask,
    openTaskSheet,
    closeTaskSheet,
    toggleCustomForm,
    setCustomSubject,
    setCustomTitle,
    setCustomEstimatedMinutes,
    submitCustomTask,
    acknowledgePinnedNote,
    pauseStopwatch,
    resumeStopwatch,
    dispose
  };
}
