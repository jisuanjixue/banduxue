// Deep headless module for the A4 Practice Sheet (巩固练习卷) modal.
// Externally exposes explicit semantic verb methods over narrow Backend / Device / Host seams;
// internally splits pure state projections (reverse-tick settlement, idempotency key lifecycle,
// bundled Spoiler-Free Socratic Guide Card targeting) from async polling & PDF printing.

import { WechatDevicePort } from "../adapters/wechat-device";
import { GuideCardModalTarget, MistakeReviewSettlementSummary } from "../types/mistake";
import {
  PracticeSheetItem,
  PracticeSheetSettleReviewsPayload,
  PracticeSheetSourceMistake,
  StaffPracticeSheetDetailPayload
} from "../types/practice-sheet";
import { formatIsoDate } from "../utils/date";
import {
  formatReviewSettlementNotice,
  generateReviewIdempotencyKey,
  MAX_PRACTICE_SHEET_MISTAKES
} from "../utils/mistakes";
import { formatApiError, ScopedAsyncController } from "../utils/request-guard";

export const PRACTICE_SHEET_QUESTION_COUNT_OPTIONS = [5, 6, 7, 8, 9, 10];

export interface SettlementMistakeRow extends PracticeSheetSourceMistake {
  isMastered: boolean;
  flaggedFailed: boolean;
  outcomeLabel: string;
}

// 1:1 view projection for components/tutor-practice-sheet-modal/index.wxml bindings.
export interface PracticeSheetViewState {
  questionCountOptions: number[];
  questionCount: number;
  loading: boolean;
  busy: boolean;
  downloadingPdf: boolean;
  publishingSheet: boolean;
  settling: boolean;
  isSettled: boolean;
  sheet: PracticeSheetItem | null;
  guideCardsExpanded: boolean;
  guideCardModalVisible: boolean;
  guideCardMistake: GuideCardModalTarget | null;
  bundledGuideRows: PracticeSheetSourceMistake[];
  failedIdsMap: Record<number, boolean>;
  settlementRows: SettlementMistakeRow[];
  passCount: number;
  failedCount: number;
  pendingIdempotencyKey: string;
  noticeMessage: string;
  errorMessage: string;
}

export interface PracticeSheetContextInput {
  visible: boolean;
  studentId: number;
  selectedMistakeIds: ReadonlyArray<number>;
  initialSheetId: number;
}

export interface PracticeSheetSettledEvent {
  summary: MistakeReviewSettlementSummary;
  idempotentReplay: boolean;
}

// Remote-but-owned Seam: 5 Rails 8 Practice Sheet endpoints.
export interface PracticeSheetBackendPort {
  fetchPracticeSheet(studentId: number, sheetId: number): Promise<StaffPracticeSheetDetailPayload>;
  createPracticeSheet(
    studentId: number,
    payload: {
      mistake_ids: number[];
      question_count: number;
      practice_date: string;
    }
  ): Promise<StaffPracticeSheetDetailPayload>;
  retryPracticeSheet(studentId: number, sheetId: number): Promise<StaffPracticeSheetDetailPayload>;
  settlePracticeSheetReviews(
    studentId: number,
    sheetId: number,
    payload: {
      failed_mistake_ids: number[];
      idempotency_key: string;
      review_date: string;
    }
  ): Promise<PracticeSheetSettleReviewsPayload>;
  confirmPublishPracticeSheet(
    studentId: number,
    sheetId: number
  ): Promise<StaffPracticeSheetDetailPayload>;
}

// True-external Seam narrowed directly from WechatDevicePort.
export type PracticeSheetDevicePort = Pick<WechatDevicePort, "openRemoteDocument">;

// Explicit UI & event output Seam.
export interface PracticeSheetHost {
  render(patch: Partial<PracticeSheetViewState>): void;
  notifyUpdated(): void;
  notifySettled(detail: PracticeSheetSettledEvent): void;
  requestClose(): void;
}

export interface PracticeSheetFlowOptions {
  pollIntervalMs?: number;
  pollMaxAttempts?: number;
  now?: () => Date;
  generateIdempotencyKey?: (sheetId: number) => string;
}

export interface PracticeSheetFlow {
  getState(): Readonly<PracticeSheetViewState>;
  syncContext(context: PracticeSheetContextInput): Promise<void>;
  pickQuestionCount(count: number): void;
  generateSheet(): Promise<void>;
  retrySheet(): Promise<void>;
  refreshSheet(): Promise<void>;
  toggleFailedMistake(mistakeId: number): void;
  openPdfForPrint(): Promise<void>;
  settleReviews(): Promise<void>;
  confirmPublishSheet(): Promise<void>;
  toggleGuideCardsPreview(): void;
  openGuideCardModal(mistakeId: number): void;
  closeGuideCardModal(): void;
  syncAfterGuideCardUpdated(): Promise<void>;
  close(): void;
  dispose(): void;
}

// --- Private Functional Core ---

type ActivityPhase = "idle" | "busy" | "downloading_pdf" | "publishing" | "settling";

interface PracticeSheetCoreState {
  questionCount: number;
  loading: boolean;
  phase: ActivityPhase;
  isSettled: boolean;
  sheet: PracticeSheetItem | null;
  guideCardsExpanded: boolean;
  guideCardModalVisible: boolean;
  guideCardMistake: GuideCardModalTarget | null;
  bundledGuideRows: PracticeSheetSourceMistake[];
  failedIdsMap: Record<number, boolean>;
  settlementRows: SettlementMistakeRow[];
  passCount: number;
  failedCount: number;
  pendingIdempotencyKey: string;
  noticeMessage: string;
  errorMessage: string;
}

const VIEW_STATE_KEYS: ReadonlyArray<keyof PracticeSheetViewState> = [
  "questionCountOptions",
  "questionCount",
  "loading",
  "busy",
  "downloadingPdf",
  "publishingSheet",
  "settling",
  "isSettled",
  "sheet",
  "guideCardsExpanded",
  "guideCardModalVisible",
  "guideCardMistake",
  "bundledGuideRows",
  "failedIdsMap",
  "settlementRows",
  "passCount",
  "failedCount",
  "pendingIdempotencyKey",
  "noticeMessage",
  "errorMessage"
];

function createInitialCoreState(): PracticeSheetCoreState {
  return {
    questionCount: 6,
    loading: false,
    phase: "idle",
    isSettled: false,
    sheet: null,
    guideCardsExpanded: false,
    guideCardModalVisible: false,
    guideCardMistake: null,
    bundledGuideRows: [],
    failedIdsMap: {},
    settlementRows: [],
    passCount: 0,
    failedCount: 0,
    pendingIdempotencyKey: "",
    noticeMessage: "",
    errorMessage: ""
  };
}

function projectView(core: PracticeSheetCoreState): PracticeSheetViewState {
  return {
    questionCountOptions: PRACTICE_SHEET_QUESTION_COUNT_OPTIONS,
    questionCount: core.questionCount,
    loading: core.loading,
    busy: core.phase === "busy",
    downloadingPdf: core.phase === "downloading_pdf",
    publishingSheet: core.phase === "publishing",
    settling: core.phase === "settling",
    isSettled: core.isSettled,
    sheet: core.sheet,
    guideCardsExpanded: core.guideCardsExpanded,
    guideCardModalVisible: core.guideCardModalVisible,
    guideCardMistake: core.guideCardMistake,
    bundledGuideRows: core.bundledGuideRows,
    failedIdsMap: core.failedIdsMap,
    settlementRows: core.settlementRows,
    passCount: core.passCount,
    failedCount: core.failedCount,
    pendingIdempotencyKey: core.pendingIdempotencyKey,
    noticeMessage: core.noticeMessage,
    errorMessage: core.errorMessage
  };
}

function diffView(
  prev: PracticeSheetViewState,
  next: PracticeSheetViewState
): Partial<PracticeSheetViewState> {
  const patch: Partial<PracticeSheetViewState> = {};
  for (const key of VIEW_STATE_KEYS) {
    if (!Object.is(prev[key], next[key])) {
      (patch as Record<string, unknown>)[key] = next[key];
    }
  }
  return patch;
}

function isSheetInFlight(sheet: PracticeSheetItem | null): boolean {
  return Boolean(sheet && (sheet.status === "queued" || sheet.status === "generating"));
}

// Projects reverse-tick settlement rows and pass/fail counters from a PracticeSheet payload.
// Locks settlement to read-only once `latest_review_batch` is present.
function reconcileSheetState(
  core: PracticeSheetCoreState,
  sheet: PracticeSheetItem | null,
  options: { resetSelection?: boolean; failedIdsMap?: Record<number, boolean> } = {}
): PracticeSheetCoreState {
  const sourceMistakes = sheet?.source_mistakes || [];
  const isSettled = Boolean(sheet?.latest_review_batch);
  const baseMap: Record<number, boolean> =
    options.resetSelection || isSettled
      ? {}
      : { ...(options.failedIdsMap ?? core.failedIdsMap) };
  const validIds = new Set(
    sourceMistakes.filter((item) => item.status !== "mastered").map((item) => item.id)
  );
  const cleanMap: Record<number, boolean> = {};

  Object.keys(baseMap).forEach((rawKey) => {
    const id = Number(rawKey);
    if (baseMap[id] && validIds.has(id)) {
      cleanMap[id] = true;
    }
  });

  const settlementRows: SettlementMistakeRow[] = sourceMistakes.map((item) => {
    const isMastered = item.status === "mastered";
    const flaggedFailed = !isSettled && !isMastered && Boolean(cleanMap[item.id]);
    return {
      ...item,
      isMastered,
      flaggedFailed,
      outcomeLabel: isMastered
        ? "已巩固已通关 · 跳过结算"
        : flaggedFailed
          ? "已勾仍错 · 将回流待订正"
          : item.next_pass_stage_label || "复测通过"
    };
  });

  const settleableRows = settlementRows.filter((row) => !row.isMastered);
  const failedCount = settleableRows.filter((row) => row.flaggedFailed).length;
  const passCount = settleableRows.length - failedCount;
  const bundledGuideRows = sourceMistakes.filter((item) => Boolean(item.guide_card));

  return {
    ...core,
    sheet,
    isSettled,
    bundledGuideRows,
    failedIdsMap: cleanMap,
    settlementRows,
    passCount,
    failedCount,
    pendingIdempotencyKey: options.resetSelection || isSettled ? "" : core.pendingIdempotencyKey
  };
}

function normalizeSelectedMistakeIds(ids: ReadonlyArray<number>): number[] {
  return (ids || []).map((id) => Number(id)).filter((id) => id > 0);
}

// --- Imperative Shell ---

export function createPracticeSheetFlow(
  ports: { backend: PracticeSheetBackendPort; device: PracticeSheetDevicePort },
  host: PracticeSheetHost,
  options?: PracticeSheetFlowOptions
): PracticeSheetFlow {
  const now = options?.now ?? (() => new Date());
  const generateIdempotencyKey = options?.generateIdempotencyKey ?? generateReviewIdempotencyKey;
  const asyncController = new ScopedAsyncController();

  let disposed = false;
  let context: PracticeSheetContextInput = {
    visible: false,
    studentId: 0,
    selectedMistakeIds: [],
    initialSheetId: 0
  };
  let openedKey = "";

  let core = createInitialCoreState();
  let view = projectView(core);

  function commit(nextCore: PracticeSheetCoreState): void {
    core = nextCore;
    const nextView = projectView(nextCore);
    const patch = diffView(view, nextView);
    view = nextView;
    if (!disposed && Object.keys(patch).length > 0) {
      host.render(patch);
    }
  }

  function contextKey(): string {
    return !disposed && context.visible && context.studentId > 0
      ? String(context.studentId)
      : "";
  }

  function todayIsoDate(): string {
    return formatIsoDate(now());
  }

  function schedulePoll(sheetId: number): void {
    const studentId = context.studentId;
    if (!studentId || !context.visible || disposed) {
      return;
    }
    asyncController.poll({
      getContextKey: contextKey,
      intervalMs: options?.pollIntervalMs,
      maxAttempts: options?.pollMaxAttempts,
      tick: () => ports.backend.fetchPracticeSheet(studentId, sheetId),
      shouldContinue: ({ practice_sheet }) => isSheetInFlight(practice_sheet),
      onTick: ({ practice_sheet }) => {
        commit(reconcileSheetState(core, practice_sheet));
      },
      onComplete: () => {
        if (!disposed) {
          host.notifyUpdated();
        }
      },
      onTimeout: () => {
        commit({
          ...core,
          noticeMessage: "巩固练习卷仍在后台排版中，请稍后点击“刷新状态”查看最新进度。"
        });
      }
    });
  }

  async function loadSheetDetail(sheetId: number): Promise<void> {
    const studentId = context.studentId;
    if (!studentId || !sheetId || disposed) {
      return;
    }
    await asyncController.run({
      getContextKey: contextKey,
      onStart: () => commit({ ...core, loading: true, errorMessage: "" }),
      task: () => ports.backend.fetchPracticeSheet(studentId, sheetId),
      onSuccess: ({ practice_sheet }) => {
        commit(reconcileSheetState(core, practice_sheet, { resetSelection: true }));
        if (isSheetInFlight(practice_sheet)) {
          schedulePoll(practice_sheet.id);
        } else {
          host.notifyUpdated();
        }
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "加载巩固练习卷详情失败，请稍后重试")
        });
      },
      onFinally: () => commit({ ...core, loading: false })
    });
  }

  async function runSheetGeneration(
    action: () => Promise<StaffPracticeSheetDetailPayload>,
    messages: { ready: string; pending: string; fallbackError: string }
  ): Promise<void> {
    await asyncController.run({
      getContextKey: contextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "busy",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: action,
      onSuccess: ({ practice_sheet }) => {
        commit({
          ...reconcileSheetState(core, practice_sheet, { resetSelection: true }),
          noticeMessage: practice_sheet.status === "ready" ? messages.ready : messages.pending
        });
        host.notifyUpdated();
        if (isSheetInFlight(practice_sheet)) {
          schedulePoll(practice_sheet.id);
        }
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, messages.fallbackError)
        });
      },
      onFinally: () => {
        if (core.phase === "busy") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function syncContext(nextContext: PracticeSheetContextInput): Promise<void> {
    if (disposed) {
      return;
    }
    const cleanIds = normalizeSelectedMistakeIds(nextContext.selectedMistakeIds);
    context = {
      visible: Boolean(nextContext.visible),
      studentId: Number(nextContext.studentId || 0),
      selectedMistakeIds: cleanIds,
      initialSheetId: Number(nextContext.initialSheetId || 0)
    };

    if (!context.visible) {
      openedKey = "";
      asyncController.dispose();
      commit({
        ...core,
        loading: false,
        phase: "idle",
        isSettled: false,
        guideCardsExpanded: false,
        guideCardModalVisible: false,
        guideCardMistake: null,
        bundledGuideRows: [],
        failedIdsMap: {},
        settlementRows: [],
        passCount: 0,
        failedCount: 0,
        pendingIdempotencyKey: ""
      });
      return;
    }

    const nextKey = `${context.studentId}:${context.initialSheetId}:${cleanIds.join(",")}`;
    if (openedKey === nextKey) {
      return;
    }
    openedKey = nextKey;

    commit({
      ...core,
      noticeMessage: "",
      errorMessage: "",
      questionCount: 6,
      phase: "idle",
      isSettled: false,
      guideCardsExpanded: false,
      guideCardModalVisible: false,
      guideCardMistake: null,
      failedIdsMap: {},
      settlementRows: [],
      passCount: 0,
      failedCount: 0,
      pendingIdempotencyKey: ""
    });

    if (context.initialSheetId > 0) {
      await loadSheetDetail(context.initialSheetId);
    } else {
      asyncController.stopPolling();
      commit({ ...core, sheet: null, bundledGuideRows: [] });
    }
  }

  function pickQuestionCount(count: number): void {
    if (disposed) {
      return;
    }
    const nextCount = Number(count || 6);
    commit({ ...core, questionCount: nextCount, errorMessage: "" });
  }

  async function generateSheet(): Promise<void> {
    const studentId = context.studentId;
    if (!studentId || core.phase !== "idle") {
      return;
    }
    const mistakeIds = normalizeSelectedMistakeIds(context.selectedMistakeIds);
    if (mistakeIds.length < 1 || mistakeIds.length > MAX_PRACTICE_SHEET_MISTAKES) {
      commit({
        ...core,
        errorMessage: "请先在错题本勾选 1 至 10 条薄弱错题记录后再生成巩固练习卷"
      });
      return;
    }

    await runSheetGeneration(
      () =>
        ports.backend.createPracticeSheet(studentId, {
          mistake_ids: mistakeIds,
          question_count: core.questionCount,
          practice_date: todayIsoDate()
        }),
      {
        ready: "AI 变式题与 A4 巩固练习卷已生成，可直接打开微信打印。",
        pending: "已提交后台生成变式题与 A4 PDF，正在自动刷新进度...",
        fallbackError: "生成巩固练习卷失败，请稍后重试"
      }
    );
  }

  async function retrySheet(): Promise<void> {
    const studentId = context.studentId;
    const sheetId = core.sheet?.id;
    if (!studentId || !sheetId || core.phase !== "idle") {
      return;
    }
    await runSheetGeneration(() => ports.backend.retryPracticeSheet(studentId, sheetId), {
      ready: "重试成功，A4 巩固练习卷已重新排版就绪。",
      pending: "已重新发起生成，正在自动刷新状态...",
      fallbackError: "重试生成失败，请稍后重试"
    });
  }

  async function refreshSheet(): Promise<void> {
    const sheetId = core.sheet?.id;
    if (sheetId) {
      await loadSheetDetail(sheetId);
    }
  }

  // Reverse-tick handler: default is all passed; tapping flags/unflags a still-wrong mistake
  // and resets pendingIdempotencyKey so the edited failure set gets a fresh settlement batch.
  function toggleFailedMistake(mistakeId: number): void {
    const sheet = core.sheet;
    if (disposed || !mistakeId || !sheet || core.phase === "settling" || core.isSettled) {
      return;
    }
    const targetRow = core.settlementRows.find((row) => row.id === mistakeId);
    if (!targetRow || targetRow.isMastered) {
      return;
    }

    const nextMap: Record<number, boolean> = { ...core.failedIdsMap };
    if (nextMap[mistakeId]) {
      delete nextMap[mistakeId];
    } else {
      nextMap[mistakeId] = true;
    }

    const reconciled = reconcileSheetState(core, sheet, { failedIdsMap: nextMap });
    commit({
      ...reconciled,
      pendingIdempotencyKey: "",
      errorMessage: ""
    });
  }

  async function openPdfForPrint(): Promise<void> {
    const studentId = context.studentId;
    const sheet = core.sheet;
    if (!studentId || !sheet || core.phase !== "idle") {
      return;
    }

    await asyncController.run({
      getContextKey: contextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "downloading_pdf",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: async () => {
        // Refresh detail before download to obtain a fresh 15-minute private signed PDF URL.
        const { practice_sheet } = await ports.backend.fetchPracticeSheet(studentId, sheet.id);
        const doc = await ports.device.openRemoteDocument({
          url: practice_sheet.pdf_file?.signed_url,
          fileType: "pdf",
          showMenu: true
        });
        if (doc.status === "download_failed" || doc.status === "open_failed") {
          throw new Error(doc.message);
        }
        return { practice_sheet, opened: doc.status === "opened" };
      },
      onSuccess: ({ practice_sheet, opened }) => {
        const reconciled = reconcileSheetState(core, practice_sheet);
        if (!opened) {
          commit({
            ...reconciled,
            errorMessage: "当前巩固练习卷尚未生成可下载的 A4 PDF 文件"
          });
          return;
        }
        commit({
          ...reconciled,
          noticeMessage: "已在微信文档中打开 A4 PDF，可点击右上角菜单直接隔空打印或转发打印。"
        });
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: error instanceof Error ? error.message : "打开 A4 PDF 失败，请稍后重试"
        });
      },
      onFinally: () => {
        if (core.phase === "downloading_pdf") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  // One-tap reverse-tick batch settlement with retry-safe client idempotency_key.
  async function settleReviews(): Promise<void> {
    const studentId = context.studentId;
    const sheet = core.sheet;
    if (
      !studentId ||
      !sheet ||
      core.phase !== "idle" ||
      core.isSettled ||
      sheet.all_source_mistakes_mastered
    ) {
      return;
    }

    const failedMistakeIds = Object.keys(core.failedIdsMap)
      .filter((key) => Boolean(core.failedIdsMap[Number(key)]))
      .map((key) => Number(key));
    const idempotencyKey = core.pendingIdempotencyKey || generateIdempotencyKey(sheet.id);

    await asyncController.run({
      getContextKey: contextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "settling",
          pendingIdempotencyKey: idempotencyKey,
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () =>
        ports.backend.settlePracticeSheetReviews(studentId, sheet.id, {
          failed_mistake_ids: failedMistakeIds,
          idempotency_key: idempotencyKey,
          review_date: todayIsoDate()
        }),
      onSuccess: (res) => {
        const notice = formatReviewSettlementNotice(res.summary, res.idempotent_replay);
        commit({
          ...reconcileSheetState(core, res.practice_sheet, { resetSelection: true }),
          noticeMessage: notice
        });
        host.notifySettled({
          summary: res.summary,
          idempotentReplay: res.idempotent_replay
        });
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "提交复测结算失败，可点击重试（不会重复推进档位）")
        });
      },
      onFinally: () => {
        if (core.phase === "settling") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function confirmPublishSheet(): Promise<void> {
    const studentId = context.studentId;
    const sheet = core.sheet;
    if (!studentId || !sheet || core.phase !== "idle" || sheet.status !== "ready") {
      return;
    }

    await asyncController.run({
      getContextKey: contextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "publishing",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () => ports.backend.confirmPublishPracticeSheet(studentId, sheet.id),
      onSuccess: (res) => {
        const releasedCount = res.published_guide_card_count || 0;
        commit({
          ...reconcileSheetState(core, res.practice_sheet),
          noticeMessage:
            releasedCount > 0
              ? `已确认下发巩固练习卷，并同步放行 ${releasedCount} 张防剧透启发式讲题卡（家长端参考答案默认折叠）。`
              : "已确认下发本份巩固练习卷并记录核验状态。"
        });
        host.notifyUpdated();
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "确认下发巩固练习卷失败，请稍后重试")
        });
      },
      onFinally: () => {
        if (core.phase === "publishing") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  function toggleGuideCardsPreview(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, guideCardsExpanded: !core.guideCardsExpanded });
  }

  function openGuideCardModal(mistakeId: number): void {
    const sheet = core.sheet;
    const source = core.bundledGuideRows.find((item) => item.id === mistakeId);
    if (disposed || !mistakeId || !sheet || !source) {
      return;
    }
    commit({
      ...core,
      guideCardModalVisible: true,
      guideCardMistake: {
        id: source.id,
        subject: source.subject,
        recorded_date: sheet.practice_date,
        question_summary: source.question_summary,
        cause_diagnosis: "",
        guide_card: source.guide_card
      }
    });
  }

  function closeGuideCardModal(): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      guideCardModalVisible: false,
      guideCardMistake: null
    });
  }

  async function syncAfterGuideCardUpdated(): Promise<void> {
    const sheetId = core.sheet?.id;
    if (sheetId) {
      await loadSheetDetail(sheetId);
    }
  }

  function close(): void {
    if (disposed) {
      return;
    }
    asyncController.dispose();
    if (core.phase !== "idle") {
      commit({ ...core, phase: "idle" });
    }
    host.requestClose();
  }

  function dispose(): void {
    disposed = true;
    openedKey = "";
    asyncController.dispose();
  }

  return {
    getState: () => view,
    syncContext,
    pickQuestionCount,
    generateSheet,
    retrySheet,
    refreshSheet,
    toggleFailedMistake,
    openPdfForPrint,
    settleReviews,
    confirmPublishSheet,
    toggleGuideCardsPreview,
    openGuideCardModal,
    closeGuideCardModal,
    syncAfterGuideCardUpdated,
    close,
    dispose
  };
}
