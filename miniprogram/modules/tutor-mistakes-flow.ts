// Deep headless module for the Tutor Mistake Book & Spaced Review panel (错题巩固面板).
// Externally exposes explicit semantic verb methods over narrow Backend / Device / Host seams;
// internally keeps pure selection/preselect/prioritization transitions separate from async
// bootstrap guards, photo picking locks, and silent AI extraction polling.

import { WechatDevicePort } from "../adapters/wechat-device";
import {
  GuideCardModalTarget,
  MistakeExtractionActionPayload,
  MistakeExtractionItem,
  MistakeRecordItem,
  MistakeReviewOutcome,
  MistakeReviewSettlementSummary,
  MistakeStatus,
  MistakeSummary,
  StaffMistakesPayload,
  StudentReviewQueueSummary
} from "../types/mistake";
import { PracticeSheetItem, StaffPracticeSheetsPayload } from "../types/practice-sheet";
import { StudentItem, TutorStudentsPayload } from "../types/student";
import { formatIsoDate } from "../utils/date";
import {
  formatReviewSettlementNotice,
  MAX_PRACTICE_SHEET_MISTAKES,
  MISTAKE_STATUS_FILTER_OPTIONS,
  MISTAKE_SUBJECT_FILTER_OPTIONS,
  prioritizePracticeMistakeIds
} from "../utils/mistakes";
import { formatApiError, RequestGuard, ScopedAsyncController } from "../utils/request-guard";

export interface MistakeCardView extends MistakeRecordItem {
  selected: boolean;
}

export type MistakeSheetAction = "edit" | "review_passed" | "review_failed" | "preview_photo";

export const EMPTY_REVIEW_QUEUE: StudentReviewQueueSummary = {
  as_of_date: "",
  due_total_count: 0,
  due_today_count: 0,
  overdue_count: 0,
  upcoming_count: 0,
  max_overdue_days: 0,
  preselected_review_mistake_ids: []
};

const EMPTY_MISTAKE_SUMMARY: MistakeSummary = {
  total_count: 0,
  pending_count: 0,
  corrected_count: 0,
  mastered_count: 0
};

// 1:1 view projection for components/tutor-mistakes-panel/index.wxml bindings.
export interface TutorMistakesViewState {
  loadingStudents: boolean;
  loadingMistakes: boolean;
  busy: boolean;
  students: StudentItem[];
  selectedStudentId: number;
  selectedStudent: StudentItem | null;
  subjectFilterOptions: typeof MISTAKE_SUBJECT_FILTER_OPTIONS;
  statusOptions: typeof MISTAKE_STATUS_FILTER_OPTIONS;
  selectedSubject: string;
  selectedStatus: string;
  summary: MistakeSummary;
  reviewQueue: StudentReviewQueueSummary;
  hasAutoPreselectedForStudent: boolean;
  activeExtractions: MistakeExtractionItem[];
  practiceSheets: PracticeSheetItem[];
  mistakes: MistakeCardView[];
  selectedIdsMap: Record<number, boolean>;
  selectedMistakeIds: number[];
  selectedCount: number;
  practiceModalVisible: boolean;
  practiceModalSheetId: number;
  noticeMessage: string;
  errorMessage: string;
  editorVisible: boolean;
  editorMode: "create" | "edit";
  editingMistake: MistakeRecordItem | null;
  editingExtractionId: number;
  editingPhotoUrl: string;
  guideCardModalVisible: boolean;
  guideCardMistake: GuideCardModalTarget | null;
  mistakeSheetVisible: boolean;
  activeSheetMistake: MistakeCardView | null;
}

// Remote-but-owned Seam: 7 Rails 8 Tutor Students / Mistakes / Practice Sheets endpoints.
export interface TutorMistakesBackendPort {
  fetchTutorStudents(filters?: { lifecycle_status?: "in_care" }): Promise<TutorStudentsPayload>;
  fetchStudentMistakes(
    studentId: number,
    filters: { subject?: string; status?: string }
  ): Promise<StaffMistakesPayload>;
  fetchPracticeSheets(studentId: number): Promise<StaffPracticeSheetsPayload>;
  uploadExtractionPhoto(
    studentId: number,
    params: { filePath: string; recorded_date: string }
  ): Promise<MistakeExtractionActionPayload>;
  retryExtraction(
    studentId: number,
    extractionId: number
  ): Promise<MistakeExtractionActionPayload>;
  updateMistakeStatus(
    studentId: number,
    mistakeId: number,
    status: MistakeStatus
  ): Promise<{ mistake: MistakeRecordItem }>;
  recordManualReview(
    studentId: number,
    mistakeId: number,
    payload: { outcome: MistakeReviewOutcome; review_date: string }
  ): Promise<{ mistake: MistakeRecordItem }>;
}

// True-external Seam narrowed directly from WechatDevicePort.
export type TutorMistakesDevicePort = Pick<WechatDevicePort, "pickImage" | "previewImages">;

// Explicit UI output Seam.
export interface TutorMistakesHost {
  render(patch: Partial<TutorMistakesViewState>): void;
}

export interface TutorMistakesFlowOptions {
  pollIntervalMs?: number;
  pollMaxAttempts?: number;
  now?: () => Date;
}

export interface TutorMistakesFlow {
  getState(): Readonly<TutorMistakesViewState>;
  bootstrapStudents(): Promise<void>;
  selectStudent(studentId: number): Promise<void>;
  selectSubjectFilter(subject: string): Promise<void>;
  selectStatusFilter(status: string): Promise<void>;
  toggleSelectMistake(mistakeId: number): void;
  uploadMistakePhoto(): Promise<void>;
  retryExtraction(extractionId: number): Promise<void>;
  advanceStatus(mistakeId: number, nextStatus: MistakeStatus): Promise<void>;
  recordManualReview(mistakeId: number, outcome: MistakeReviewOutcome): Promise<void>;
  openManualCreate(extractionId: number, photoUrl: string): void;
  openEditMistake(mistakeId: number): void;
  closeEditor(): void;
  handleMistakeEditorSaved(mode: "create" | "edit"): Promise<void>;
  openMistakeSheet(mistakeId: number): void;
  closeMistakeSheet(): void;
  handleMistakeSheetAction(action: MistakeSheetAction): Promise<void>;
  openGuideCard(mistakeId: number): void;
  closeGuideCardModal(): void;
  handleGuideCardUpdated(): Promise<void>;
  previewPhoto(url: string): Promise<void>;
  openPracticeSheetExport(): void;
  exportDueReviewSheet(): void;
  openExistingPracticeSheet(sheetId: number): void;
  closePracticeModal(): void;
  handlePracticeModalUpdated(): Promise<void>;
  handlePracticeModalMastered(masteredCount: number): Promise<void>;
  handlePracticeModalSettled(detail: {
    summary?: MistakeReviewSettlementSummary;
    idempotentReplay?: boolean;
  }): Promise<void>;
  dispose(): void;
}

// --- Private Functional Core ---

// Mutually exclusive activity phase prevents double-tap pickers without flickering `busy`.
type ActivityPhase = "idle" | "picking_photo" | "mutating";

interface TutorMistakesCoreState {
  loadingStudents: boolean;
  loadingMistakes: boolean;
  phase: ActivityPhase;
  students: StudentItem[];
  selectedStudentId: number;
  selectedStudent: StudentItem | null;
  selectedSubject: string;
  selectedStatus: string;
  summary: MistakeSummary;
  reviewQueue: StudentReviewQueueSummary;
  hasAutoPreselectedForStudent: boolean;
  activeExtractions: MistakeExtractionItem[];
  practiceSheets: PracticeSheetItem[];
  mistakes: MistakeCardView[];
  selectedIdsMap: Record<number, boolean>;
  selectedMistakeIds: number[];
  selectedCount: number;
  practiceModalVisible: boolean;
  practiceModalSheetId: number;
  noticeMessage: string;
  errorMessage: string;
  editorVisible: boolean;
  editorMode: "create" | "edit";
  editingMistake: MistakeRecordItem | null;
  editingExtractionId: number;
  editingPhotoUrl: string;
  guideCardModalVisible: boolean;
  guideCardMistake: GuideCardModalTarget | null;
  mistakeSheetVisible: boolean;
  activeSheetMistake: MistakeCardView | null;
}

const VIEW_STATE_KEYS: ReadonlyArray<keyof TutorMistakesViewState> = [
  "loadingStudents",
  "loadingMistakes",
  "busy",
  "students",
  "selectedStudentId",
  "selectedStudent",
  "subjectFilterOptions",
  "statusOptions",
  "selectedSubject",
  "selectedStatus",
  "summary",
  "reviewQueue",
  "hasAutoPreselectedForStudent",
  "activeExtractions",
  "practiceSheets",
  "mistakes",
  "selectedIdsMap",
  "selectedMistakeIds",
  "selectedCount",
  "practiceModalVisible",
  "practiceModalSheetId",
  "noticeMessage",
  "errorMessage",
  "editorVisible",
  "editorMode",
  "editingMistake",
  "editingExtractionId",
  "editingPhotoUrl",
  "guideCardModalVisible",
  "guideCardMistake",
  "mistakeSheetVisible",
  "activeSheetMistake"
];

function createInitialCoreState(): TutorMistakesCoreState {
  return {
    loadingStudents: false,
    loadingMistakes: false,
    phase: "idle",
    students: [],
    selectedStudentId: 0,
    selectedStudent: null,
    selectedSubject: "",
    selectedStatus: "",
    summary: { ...EMPTY_MISTAKE_SUMMARY },
    reviewQueue: { ...EMPTY_REVIEW_QUEUE },
    hasAutoPreselectedForStudent: false,
    activeExtractions: [],
    practiceSheets: [],
    mistakes: [],
    selectedIdsMap: {},
    selectedMistakeIds: [],
    selectedCount: 0,
    practiceModalVisible: false,
    practiceModalSheetId: 0,
    noticeMessage: "",
    errorMessage: "",
    editorVisible: false,
    editorMode: "create",
    editingMistake: null,
    editingExtractionId: 0,
    editingPhotoUrl: "",
    guideCardModalVisible: false,
    guideCardMistake: null,
    mistakeSheetVisible: false,
    activeSheetMistake: null
  };
}

function projectView(core: TutorMistakesCoreState): TutorMistakesViewState {
  return {
    loadingStudents: core.loadingStudents,
    loadingMistakes: core.loadingMistakes,
    busy: core.phase === "mutating",
    students: core.students,
    selectedStudentId: core.selectedStudentId,
    selectedStudent: core.selectedStudent,
    subjectFilterOptions: MISTAKE_SUBJECT_FILTER_OPTIONS,
    statusOptions: MISTAKE_STATUS_FILTER_OPTIONS,
    selectedSubject: core.selectedSubject,
    selectedStatus: core.selectedStatus,
    summary: core.summary,
    reviewQueue: core.reviewQueue,
    hasAutoPreselectedForStudent: core.hasAutoPreselectedForStudent,
    activeExtractions: core.activeExtractions,
    practiceSheets: core.practiceSheets,
    mistakes: core.mistakes,
    selectedIdsMap: core.selectedIdsMap,
    selectedMistakeIds: core.selectedMistakeIds,
    selectedCount: core.selectedCount,
    practiceModalVisible: core.practiceModalVisible,
    practiceModalSheetId: core.practiceModalSheetId,
    noticeMessage: core.noticeMessage,
    errorMessage: core.errorMessage,
    editorVisible: core.editorVisible,
    editorMode: core.editorMode,
    editingMistake: core.editingMistake,
    editingExtractionId: core.editingExtractionId,
    editingPhotoUrl: core.editingPhotoUrl,
    guideCardModalVisible: core.guideCardModalVisible,
    guideCardMistake: core.guideCardMistake,
    mistakeSheetVisible: core.mistakeSheetVisible,
    activeSheetMistake: core.activeSheetMistake
  };
}

function diffView(
  prev: TutorMistakesViewState,
  next: TutorMistakesViewState
): Partial<TutorMistakesViewState> {
  const patch: Partial<TutorMistakesViewState> = {};
  for (const key of VIEW_STATE_KEYS) {
    if (!Object.is(prev[key], next[key])) {
      (patch as Record<string, unknown>)[key] = next[key];
    }
  }
  return patch;
}

function hasInFlightExtractions(extractions: ReadonlyArray<MistakeExtractionItem>): boolean {
  return (extractions || []).some(
    (ext) => ext.status === "queued" || ext.status === "processing"
  );
}

// Reconciles mistakes payload while preserving off-filter manual selections, auto-preselecting
// due/overdue review items on first load per student, and unselecting newly mastered records.
function reconcileMistakesPayload(
  core: TutorMistakesCoreState,
  payload: StaffMistakesPayload,
  practiceSheets?: PracticeSheetItem[]
): TutorMistakesCoreState {
  const reviewQueue: StudentReviewQueueSummary = payload.review_queue || {
    ...EMPTY_REVIEW_QUEUE
  };
  const preselectedIds = reviewQueue.preselected_review_mistake_ids || [];
  const selectedMap: Record<number, boolean> = { ...core.selectedIdsMap };
  let hasAutoPreselected = core.hasAutoPreselectedForStudent;

  if (!hasAutoPreselected && preselectedIds.length > 0 && Object.keys(selectedMap).length === 0) {
    for (const id of preselectedIds.slice(0, MAX_PRACTICE_SHEET_MISTAKES)) {
      selectedMap[id] = true;
    }
    hasAutoPreselected = true;
  }

  for (const item of payload.mistakes || []) {
    if (item.status === "mastered" && selectedMap[item.id]) {
      delete selectedMap[item.id];
    }
  }

  const views: MistakeCardView[] = (payload.mistakes || []).map((item) => ({
    ...item,
    selected: item.status !== "mastered" && Boolean(selectedMap[item.id])
  }));
  const rawSelectedIds = Object.keys(selectedMap)
    .filter((key) => Boolean(selectedMap[Number(key)]))
    .map((key) => Number(key));
  const selectedMistakeIds =
    rawSelectedIds.length > 0
      ? prioritizePracticeMistakeIds(rawSelectedIds, preselectedIds, rawSelectedIds.length)
      : [];

  return {
    ...core,
    summary: payload.summary,
    reviewQueue,
    hasAutoPreselectedForStudent: hasAutoPreselected,
    activeExtractions: payload.active_extractions || [],
    mistakes: views,
    mistakeSheetVisible: false,
    activeSheetMistake: null,
    selectedIdsMap: selectedMap,
    selectedMistakeIds,
    selectedCount: selectedMistakeIds.length,
    practiceSheets: practiceSheets !== undefined ? practiceSheets : core.practiceSheets
  };
}

// --- Imperative Shell ---

export function createTutorMistakesFlow(
  ports: { backend: TutorMistakesBackendPort; device: TutorMistakesDevicePort },
  host: TutorMistakesHost,
  options?: TutorMistakesFlowOptions
): TutorMistakesFlow {
  const now = options?.now ?? (() => new Date());
  const bootstrapGuard = new RequestGuard();
  const asyncController = new ScopedAsyncController();

  let disposed = false;
  let core = createInitialCoreState();
  let view = projectView(core);

  // 读取最新 core 状态，供跨 commit()/await 后安全读取阶段，避免 TypeScript 沿用前置守卫对 core.phase 的 "idle" 窄化
  function getCore(): TutorMistakesCoreState {
    return core;
  }

  function commit(nextCore: TutorMistakesCoreState): void {
    core = nextCore;
    const nextView = projectView(nextCore);
    const patch = diffView(view, nextView);
    view = nextView;
    if (!disposed && Object.keys(patch).length > 0) {
      host.render(patch);
    }
  }

  function studentContextKey(): string {
    return !disposed && core.selectedStudentId > 0 ? String(core.selectedStudentId) : "";
  }

  function currentFilters(): { subject?: string; status?: string } {
    return {
      subject: core.selectedSubject || undefined,
      status: core.selectedStatus || undefined
    };
  }

  function todayIsoDate(): string {
    return formatIsoDate(now());
  }

  function scheduleExtractionPoll(studentId: number): void {
    // Bounded silent polling fetches ONLY mistakes/extractions, skipping redundant practice sheet reloads.
    asyncController.poll({
      getContextKey: studentContextKey,
      intervalMs: options?.pollIntervalMs,
      maxAttempts: options?.pollMaxAttempts,
      tick: () => ports.backend.fetchStudentMistakes(studentId, currentFilters()),
      shouldContinue: (payload) => hasInFlightExtractions(payload.active_extractions || []),
      onTick: (payload) => {
        commit(reconcileMistakesPayload(core, payload));
      },
      onTimeout: () => {
        commit({
          ...core,
          noticeMessage: "AI 错题识题仍在后台排队处理，可稍后点击切换或手动刷新查看最新结果。"
        });
      }
    });
  }

  async function loadStudentMistakes(
    studentId?: number,
    loadOptions: { silent?: boolean } = {}
  ): Promise<void> {
    const targetId = studentId ?? core.selectedStudentId;
    if (!targetId || disposed) {
      return;
    }
    await asyncController.run({
      getContextKey: studentContextKey,
      onStart: () => {
        if (!loadOptions.silent) {
          commit({ ...core, loadingMistakes: true, errorMessage: "" });
        }
      },
      task: () =>
        Promise.all([
          ports.backend.fetchStudentMistakes(targetId, currentFilters()),
          ports.backend.fetchPracticeSheets(targetId)
        ]),
      onSuccess: ([payload, sheetsPayload]) => {
        commit(reconcileMistakesPayload(core, payload, sheetsPayload.practice_sheets || []));
        if (hasInFlightExtractions(payload.active_extractions || [])) {
          scheduleExtractionPoll(targetId);
        }
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "加载学员错题本失败，请稍后重试")
        });
      },
      onFinally: () => {
        if (core.loadingMistakes) {
          commit({ ...core, loadingMistakes: false });
        }
      }
    });
  }

  async function bootstrapStudents(): Promise<void> {
    if (disposed) {
      return;
    }
    const token = bootstrapGuard.next();
    commit({ ...core, loadingStudents: true, errorMessage: "" });

    try {
      const { students } = await ports.backend.fetchTutorStudents({ lifecycle_status: "in_care" });
      if (disposed || !bootstrapGuard.isCurrent(token)) {
        return;
      }
      const chosen = students.find((s) => s.id === core.selectedStudentId) || students[0] || null;
      if (chosen) {
        commit({
          ...core,
          students,
          selectedStudentId: chosen.id,
          selectedStudent: chosen
        });
        await loadStudentMistakes(chosen.id);
      } else {
        asyncController.dispose();
        commit({
          ...core,
          students,
          selectedStudentId: 0,
          selectedStudent: null,
          mistakes: [],
          activeExtractions: [],
          practiceSheets: [],
          reviewQueue: { ...EMPTY_REVIEW_QUEUE },
          hasAutoPreselectedForStudent: false,
          selectedIdsMap: {},
          selectedMistakeIds: [],
          selectedCount: 0
        });
      }
    } catch (error) {
      if (disposed || !bootstrapGuard.isCurrent(token)) {
        return;
      }
      commit({
        ...core,
        errorMessage: formatApiError(error, "加载学员名单失败，请稍后重试")
      });
    } finally {
      if (!disposed && bootstrapGuard.isCurrent(token) && core.loadingStudents) {
        commit({ ...core, loadingStudents: false });
      }
    }
  }

  async function selectStudent(studentId: number): Promise<void> {
    if (disposed || !studentId || studentId === core.selectedStudentId) {
      return;
    }
    asyncController.stopPolling();
    const chosen = core.students.find((s) => s.id === studentId) || null;
    commit({
      ...core,
      phase: "idle",
      selectedStudentId: studentId,
      selectedStudent: chosen,
      reviewQueue: { ...EMPTY_REVIEW_QUEUE },
      hasAutoPreselectedForStudent: false,
      selectedIdsMap: {},
      selectedMistakeIds: [],
      selectedCount: 0,
      practiceSheets: [],
      practiceModalVisible: false,
      practiceModalSheetId: 0,
      guideCardModalVisible: false,
      guideCardMistake: null,
      mistakeSheetVisible: false,
      activeSheetMistake: null,
      noticeMessage: "",
      errorMessage: ""
    });
    await loadStudentMistakes(studentId);
  }

  async function selectSubjectFilter(subject: string): Promise<void> {
    if (disposed || subject === core.selectedSubject) {
      return;
    }
    commit({ ...core, selectedSubject: subject });
    await loadStudentMistakes();
  }

  async function selectStatusFilter(status: string): Promise<void> {
    if (disposed || status === core.selectedStatus) {
      return;
    }
    commit({ ...core, selectedStatus: status });
    await loadStudentMistakes();
  }

  function toggleSelectMistake(mistakeId: number): void {
    if (disposed || !mistakeId) {
      return;
    }
    const target = core.mistakes.find((item) => item.id === mistakeId);
    if (target && target.status === "mastered") {
      commit({
        ...core,
        noticeMessage:
          "该错题已处于“巩固已通关”状态，仅“待订正”或“当场已订正”的薄弱错题可勾选导出巩固卷。"
      });
      return;
    }

    const nextMap: Record<number, boolean> = { ...core.selectedIdsMap };
    if (nextMap[mistakeId]) {
      delete nextMap[mistakeId];
    } else {
      nextMap[mistakeId] = true;
    }
    const nextMistakes = core.mistakes.map((item) =>
      item.id === mistakeId ? { ...item, selected: Boolean(nextMap[mistakeId]) } : item
    );
    const rawSelectedIds = Object.keys(nextMap)
      .filter((key) => Boolean(nextMap[Number(key)]))
      .map((key) => Number(key));
    const dueIds = core.reviewQueue.preselected_review_mistake_ids || [];
    const selectedMistakeIds =
      rawSelectedIds.length > 0
        ? prioritizePracticeMistakeIds(rawSelectedIds, dueIds, rawSelectedIds.length)
        : [];

    commit({
      ...core,
      selectedIdsMap: nextMap,
      hasAutoPreselectedForStudent: true,
      mistakes: nextMistakes,
      selectedMistakeIds,
      selectedCount: selectedMistakeIds.length,
      errorMessage: ""
    });
  }

  async function uploadMistakePhoto(): Promise<void> {
    const studentId = core.selectedStudentId;
    const expectedKey = studentContextKey();
    if (!studentId || !expectedKey || core.phase !== "idle") {
      return;
    }

    // Lock phase before invoking native picker to block double-tap races without flickering `busy`.
    commit({ ...core, phase: "picking_photo" });
    const picked = await ports.device.pickImage();
    // 通过 getCore() 读取选图结束后的最新状态，仅在仍持有 picking_photo 锁时释放回 idle
    const latestAfterPick = getCore();
    if (latestAfterPick.phase === "picking_photo") {
      commit({ ...latestAfterPick, phase: "idle" });
    }
    if (picked.status !== "picked" || studentContextKey() !== expectedKey) {
      return;
    }

    await asyncController.run({
      getContextKey: studentContextKey,
      onStart: () => commit({ ...core, phase: "mutating", errorMessage: "", noticeMessage: "" }),
      task: async () => {
        const result = await ports.backend.uploadExtractionPhoto(studentId, {
          filePath: picked.filePath,
          recorded_date: todayIsoDate()
        });
        const fresh = await ports.backend.fetchStudentMistakes(studentId, currentFilters());
        return { extraction: result.extraction, fresh };
      },
      onSuccess: ({ extraction, fresh }) => {
        let noticeMessage: string;
        if (extraction.status === "succeeded") {
          noticeMessage = `AI 已从照片自动切分并入库 ${extraction.extracted_count} 道错题记录。`;
        } else if (extraction.status === "queued" || extraction.status === "processing") {
          noticeMessage = "含错题作业原图已加密上传，后台 AI 正在切分识题...";
        } else {
          noticeMessage = extraction.error_message || "未识别出有效错题，可一键重试或手动补录。";
        }
        commit({
          ...reconcileMistakesPayload(core, fresh),
          noticeMessage
        });
        if (hasInFlightExtractions(fresh.active_extractions || [])) {
          scheduleExtractionPoll(studentId);
        }
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "上传作业原图失败，请重试")
        });
      },
      onFinally: () => {
        if (core.phase === "mutating") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function retryExtraction(extractionId: number): Promise<void> {
    const studentId = core.selectedStudentId;
    if (!extractionId || !studentId || core.phase !== "idle") {
      return;
    }
    await asyncController.run({
      getContextKey: studentContextKey,
      onStart: () => commit({ ...core, phase: "mutating", errorMessage: "", noticeMessage: "" }),
      task: async () => {
        const result = await ports.backend.retryExtraction(studentId, extractionId);
        const fresh = await ports.backend.fetchStudentMistakes(studentId, currentFilters());
        return { extraction: result.extraction, fresh };
      },
      onSuccess: ({ extraction, fresh }) => {
        const noticeMessage =
          extraction.status === "succeeded"
            ? `重试识别成功，已自动切分并入库 ${extraction.extracted_count} 道错题记录。`
            : extraction.error_message || "已重新提交 AI 视觉识题，请稍候查看结果。";
        commit({
          ...reconcileMistakesPayload(core, fresh),
          noticeMessage
        });
        if (hasInFlightExtractions(fresh.active_extractions || [])) {
          scheduleExtractionPoll(studentId);
        }
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "重试识别失败，请改为手动补录")
        });
      },
      onFinally: () => {
        if (core.phase === "mutating") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function advanceStatus(mistakeId: number, nextStatus: MistakeStatus): Promise<void> {
    const studentId = core.selectedStudentId;
    if (!mistakeId || !nextStatus || !studentId || core.phase !== "idle") {
      return;
    }
    await asyncController.run({
      getContextKey: studentContextKey,
      onStart: () => commit({ ...core, phase: "mutating", errorMessage: "", noticeMessage: "" }),
      task: async () => {
        const { mistake } = await ports.backend.updateMistakeStatus(
          studentId,
          mistakeId,
          nextStatus
        );
        const fresh = await ports.backend.fetchStudentMistakes(studentId, currentFilters());
        return { mistake, fresh };
      },
      onSuccess: ({ mistake, fresh }) => {
        commit({
          ...reconcileMistakesPayload(core, fresh),
          noticeMessage: `已将该错题状态更新为“${mistake.status_label}”。`
        });
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "更新错题状态失败，请重试")
        });
      },
      onFinally: () => {
        if (core.phase === "mutating") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function recordManualReview(
    mistakeId: number,
    outcome: MistakeReviewOutcome
  ): Promise<void> {
    const studentId = core.selectedStudentId;
    if (
      !mistakeId ||
      (outcome !== "passed" && outcome !== "failed") ||
      !studentId ||
      core.phase !== "idle"
    ) {
      return;
    }

    await asyncController.run({
      getContextKey: studentContextKey,
      onStart: () => commit({ ...core, phase: "mutating", errorMessage: "", noticeMessage: "" }),
      task: async () => {
        const { mistake } = await ports.backend.recordManualReview(studentId, mistakeId, {
          outcome,
          review_date: todayIsoDate()
        });
        const [fresh, sheetsPayload] = await Promise.all([
          ports.backend.fetchStudentMistakes(studentId, currentFilters()),
          ports.backend.fetchPracticeSheets(studentId)
        ]);
        return { mistake, fresh, practiceSheets: sheetsPayload.practice_sheets || [] };
      },
      onSuccess: ({ mistake, fresh, practiceSheets }) => {
        const noticeMessage =
          outcome === "failed"
            ? "已记录单题复测仍错，回流“待订正”并留存复测重试证据。"
            : mistake.status === "mastered"
              ? "已通过 21 天复测验证，该错题正式晋级“巩固已通关”。"
              : `单题复测通过，已推进至“${mistake.review_stage_label || mistake.status_label}”${mistake.next_review_on ? `（计划 ${mistake.next_review_on}）` : ""}。`;
        commit({
          ...reconcileMistakesPayload(core, fresh, practiceSheets),
          noticeMessage
        });
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "记录单题复测结果失败，请稍后重试")
        });
      },
      onFinally: () => {
        if (core.phase === "mutating") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  function openManualCreate(extractionId: number, photoUrl: string): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      editorVisible: true,
      editorMode: "create",
      editingMistake: null,
      editingExtractionId: extractionId,
      editingPhotoUrl: photoUrl
    });
  }

  function openEditMistake(mistakeId: number): void {
    if (disposed || !mistakeId) {
      return;
    }
    const item = core.mistakes.find((m) => m.id === mistakeId);
    if (!item) {
      return;
    }
    commit({
      ...core,
      editorVisible: true,
      editorMode: "edit",
      editingMistake: item,
      editingExtractionId: 0,
      editingPhotoUrl: item.source_photo?.signed_url || ""
    });
  }

  function closeEditor(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, editorVisible: false, editingMistake: null });
  }

  async function handleMistakeEditorSaved(mode: "create" | "edit"): Promise<void> {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      editorVisible: false,
      editingMistake: null,
      noticeMessage:
        mode === "create"
          ? "已手动补录错题记录并归入该学员个人错题本。"
          : "已保存错题记录修正内容与最新掌握状态。"
    });
    await loadStudentMistakes(core.selectedStudentId, { silent: true });
  }

  function openMistakeSheet(mistakeId: number): void {
    if (disposed || !mistakeId) {
      return;
    }
    const item = core.mistakes.find((m) => m.id === mistakeId) || null;
    if (!item) {
      return;
    }
    commit({
      ...core,
      activeSheetMistake: item,
      mistakeSheetVisible: true
    });
  }

  function closeMistakeSheet(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, mistakeSheetVisible: false });
  }

  async function handleMistakeSheetAction(action: MistakeSheetAction): Promise<void> {
    const item = core.activeSheetMistake;
    if (disposed || !item) {
      return;
    }
    commit({ ...core, mistakeSheetVisible: false });

    if (action === "edit") {
      openEditMistake(item.id);
      return;
    }
    if (action === "review_passed") {
      await recordManualReview(item.id, "passed");
      return;
    }
    if (action === "review_failed") {
      await recordManualReview(item.id, "failed");
      return;
    }
    if (action === "preview_photo") {
      await ports.device.previewImages(item.source_photo?.signed_url);
    }
  }

  function openGuideCard(mistakeId: number): void {
    if (disposed || !mistakeId) {
      return;
    }
    const item = core.mistakes.find((m) => m.id === mistakeId);
    if (!item) {
      return;
    }
    commit({
      ...core,
      guideCardModalVisible: true,
      guideCardMistake: item,
      errorMessage: "",
      noticeMessage: ""
    });
  }

  function closeGuideCardModal(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, guideCardModalVisible: false, guideCardMistake: null });
  }

  async function handleGuideCardUpdated(): Promise<void> {
    if (!disposed) {
      await loadStudentMistakes(core.selectedStudentId, { silent: true });
    }
  }

  async function previewPhoto(url: string): Promise<void> {
    if (!disposed) {
      await ports.device.previewImages(url);
    }
  }

  // One-tap banner action: pins and preselects due/overdue review mistakes (capped at 10)
  // and opens the A4 Practice Sheet modal immediately.
  function exportDueReviewSheet(): void {
    if (disposed) {
      return;
    }
    const dueIds = (core.reviewQueue.preselected_review_mistake_ids || []).slice(
      0,
      MAX_PRACTICE_SHEET_MISTAKES
    );
    if (dueIds.length === 0) {
      commit({
        ...core,
        noticeMessage: "当前暂无到期复测错题，可手动勾选下方错题导出巩固练习卷。"
      });
      return;
    }

    const nextMap: Record<number, boolean> = {};
    for (const id of dueIds) {
      nextMap[id] = true;
    }
    const nextMistakes = core.mistakes.map((item) => ({
      ...item,
      selected: item.status !== "mastered" && Boolean(nextMap[item.id])
    }));

    commit({
      ...core,
      selectedIdsMap: nextMap,
      hasAutoPreselectedForStudent: true,
      mistakes: nextMistakes,
      selectedMistakeIds: dueIds,
      selectedCount: dueIds.length,
      errorMessage: "",
      noticeMessage: "",
      practiceModalSheetId: 0,
      practiceModalVisible: true
    });
  }

  function openPracticeSheetExport(): void {
    if (disposed) {
      return;
    }
    const dueIds = core.reviewQueue.preselected_review_mistake_ids || [];
    let selectedIds = core.selectedMistakeIds;

    // If no mistakes are manually checked yet, auto-preselect due/overdue review items (capped at 10).
    if (selectedIds.length === 0 && dueIds.length > 0) {
      exportDueReviewSheet();
      return;
    }
    if (selectedIds.length === 0) {
      commit({
        ...core,
        errorMessage: "请先勾选左侧 1 至 10 条错题记录，再导出 A4 巩固练习卷。",
        noticeMessage: ""
      });
      return;
    }
    if (selectedIds.length > MAX_PRACTICE_SHEET_MISTAKES) {
      commit({
        ...core,
        errorMessage: "单份巩固练习卷最多关联 10 条错题记录，请适当取消多余勾选。",
        noticeMessage: ""
      });
      return;
    }

    selectedIds = prioritizePracticeMistakeIds(selectedIds, dueIds, MAX_PRACTICE_SHEET_MISTAKES);
    commit({
      ...core,
      selectedMistakeIds: selectedIds,
      errorMessage: "",
      noticeMessage: "",
      practiceModalSheetId: 0,
      practiceModalVisible: true
    });
  }

  function openExistingPracticeSheet(sheetId: number): void {
    if (disposed || !sheetId) {
      return;
    }
    commit({
      ...core,
      errorMessage: "",
      noticeMessage: "",
      practiceModalSheetId: sheetId,
      practiceModalVisible: true
    });
  }

  function closePracticeModal(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, practiceModalVisible: false });
  }

  async function handlePracticeModalUpdated(): Promise<void> {
    if (!disposed) {
      await loadStudentMistakes(core.selectedStudentId, { silent: true });
    }
  }

  async function handlePracticeModalMastered(masteredCount: number): Promise<void> {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      hasAutoPreselectedForStudent: false,
      selectedIdsMap: {},
      selectedMistakeIds: [],
      selectedCount: 0,
      noticeMessage:
        masteredCount > 0
          ? `已批量将 ${masteredCount} 道错题记录更新为“巩固已通关”。`
          : "已更新关联错题记录为“巩固已通关”。"
    });
    await loadStudentMistakes(core.selectedStudentId, { silent: true });
  }

  async function handlePracticeModalSettled(detail: {
    summary?: MistakeReviewSettlementSummary;
    idempotentReplay?: boolean;
  }): Promise<void> {
    if (disposed) {
      return;
    }
    const notice = detail.summary
      ? formatReviewSettlementNotice(detail.summary, Boolean(detail.idempotentReplay))
      : "已完成本份巩固练习卷的反向勾错复测结算。";
    commit({
      ...core,
      hasAutoPreselectedForStudent: false,
      selectedIdsMap: {},
      selectedMistakeIds: [],
      selectedCount: 0,
      noticeMessage: notice
    });
    await loadStudentMistakes(core.selectedStudentId, { silent: true });
  }

  function dispose(): void {
    disposed = true;
    bootstrapGuard.invalidate();
    asyncController.dispose();
  }

  return {
    getState: () => view,
    bootstrapStudents,
    selectStudent,
    selectSubjectFilter,
    selectStatusFilter,
    toggleSelectMistake,
    uploadMistakePhoto,
    retryExtraction,
    advanceStatus,
    recordManualReview,
    openManualCreate,
    openEditMistake,
    closeEditor,
    handleMistakeEditorSaved,
    openMistakeSheet,
    closeMistakeSheet,
    handleMistakeSheetAction,
    openGuideCard,
    closeGuideCardModal,
    handleGuideCardUpdated,
    previewPhoto,
    openPracticeSheetExport,
    exportDueReviewSheet,
    openExistingPracticeSheet,
    closePracticeModal,
    handlePracticeModalUpdated,
    handlePracticeModalMastered,
    handlePracticeModalSettled,
    dispose
  };
}
