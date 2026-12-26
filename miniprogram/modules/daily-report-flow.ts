// Deep headless module for the Staff 30-second AI Daily Report (每日学情日报) drawer.
// Externally exposes semantic verb methods over narrow Backend / Device / Host seams;
// internally splits pure domain transitions (Functional Core) from async polling &
// device coordination (Imperative Shell) so all 6 hard invariants stay Node-testable.

import { WechatDevicePort, VoiceRecordingSession } from "../adapters/wechat-device";
import {
  BundledGuideCardEntry,
  DailyReportRecord,
  StaffDailyReportPayload
} from "../types/daily-report";
import { HabitPointRuleItem } from "../types/incentive";
import { GuideCardModalTarget, MistakeRecordItem, MistakeStatus } from "../types/mistake";
import { buildDailyReportSharePayload, ShareSheetPayload } from "../types/share";
import { formatIsoDate } from "../utils/date";
import { formatApiError, ScopedAsyncController } from "../utils/request-guard";

export type DailyReportDraftField = "tutorNotes" | "aiHighlight" | "aiDetail" | "aiAdvice";
export type DailyReportPhotoFlag = "is_handwriting_sample" | "contains_mistake";

export interface HabitPointRuleViewItem extends HabitPointRuleItem {
  selected: boolean;
}

// 1:1 view projection for components/tutor-daily-report-drawer/index.wxml bindings.
export interface DailyReportViewState {
  loading: boolean;
  busy: boolean;
  generating: boolean;
  sending: boolean;
  recording: boolean;
  recordSeconds: number;
  workspace: StaffDailyReportPayload | null;
  report: DailyReportRecord | null;
  isReadonly: boolean;
  isNonInCareReadonly: boolean;
  tutorNotes: string;
  aiHighlight: string;
  aiDetail: string;
  aiAdvice: string;
  mistakeEditorVisible: boolean;
  editingMistake: MistakeRecordItem | null;
  bundledGuideCards: BundledGuideCardEntry[];
  guideCardsExpanded: boolean;
  guideCardModalVisible: boolean;
  guideCardMistake: GuideCardModalTarget | null;
  habitRulesView: HabitPointRuleViewItem[];
  selectedHabitRuleIds: number[];
  selectedHabitPointsTotal: number;
  noticeMessage: string;
  errorMessage: string;
}

export interface DailyReportContextInput {
  visible: boolean;
  studentId: number;
  reportDate: string;
}

export interface ConfirmSendDailyReportInput {
  report_date: string;
  ai_highlight: string;
  ai_detail: string;
  ai_advice: string;
  habit_rule_ids: number[];
}

// Remote-but-owned Seam: Rails 8 Staff Daily Report & Mistake Record endpoints.
export interface DailyReportBackendPort {
  fetchDailyReport(studentId: number, reportDate?: string): Promise<StaffDailyReportPayload>;
  uploadPhoto(
    studentId: number,
    params: { report_date: string; filePath: string }
  ): Promise<StaffDailyReportPayload>;
  updatePhotoFlags(
    studentId: number,
    photoId: number,
    payload: { is_handwriting_sample?: boolean; contains_mistake?: boolean }
  ): Promise<StaffDailyReportPayload>;
  deletePhoto(studentId: number, photoId: number): Promise<StaffDailyReportPayload>;
  uploadVoice(
    studentId: number,
    params: { report_date: string; filePath: string }
  ): Promise<StaffDailyReportPayload>;
  generateDraft(
    studentId: number,
    payload: { report_date?: string; tutor_notes?: string }
  ): Promise<StaffDailyReportPayload>;
  applyStandardTemplate(studentId: number, reportDate?: string): Promise<StaffDailyReportPayload>;
  confirmSend(
    studentId: number,
    payload: ConfirmSendDailyReportInput
  ): Promise<StaffDailyReportPayload>;
  updateMistakeStatus(
    studentId: number,
    mistakeId: number,
    status: MistakeStatus
  ): Promise<{ mistake: MistakeRecordItem }>;
}

// True-external Seam narrowed directly from WechatDevicePort (zero glue wrapper in production).
export type DailyReportDevicePort = Pick<
  WechatDevicePort,
  "pickImage" | "previewImages" | "startVoiceRecording"
>;

// Explicit UI & event output Seam isolating WeChat setData / triggerEvent mechanics.
export interface DailyReportHost {
  render(patch: Partial<DailyReportViewState>): void;
  notifyUpdated(): void;
  requestClose(): void;
  openShare(payload: ShareSheetPayload): void;
}

export interface DailyReportFlowOptions {
  pollIntervalMs?: number;
  pollMaxAttempts?: number;
  voiceMaxDurationMs?: number;
  now?: () => Date;
}

export interface DailyReportFlow {
  // Lifecycle & context synchronization
  getState(): Readonly<DailyReportViewState>;
  syncContext(context: DailyReportContextInput): Promise<void>;
  close(): void;
  dispose(): void;

  // Homework photos (Handwriting Sample / Mistake Record flags)
  addPhoto(): Promise<void>;
  togglePhotoFlag(photoId: number, flag: DailyReportPhotoFlag): Promise<void>;
  removePhoto(photoId: number): Promise<void>;
  previewPhoto(currentUrl: string): Promise<void>;

  // 15-second voice oral note capture
  startVoiceRecording(): Promise<void>;
  stopVoiceRecording(): void;
  cancelVoiceRecording(): void;

  // Daily Report draft authoring
  setDraftField(field: DailyReportDraftField, value: string): void;
  generateDraft(): Promise<void>;
  applyStandardTemplate(): Promise<void>;

  // Habit Points, Human-in-the-Loop Confirm Send & WeChat card share
  toggleHabitRule(ruleId: number): void;
  confirmSend(): Promise<void>;
  shareSentReport(): void;

  // Mistake Record & bundled Spoiler-Free Socratic Guide Card review
  openMistakeEditor(mistakeId: number): void;
  closeMistakeEditor(): void;
  syncAfterMistakeSaved(): Promise<void>;
  advanceMistakeStatus(mistakeId: number, nextStatus: MistakeStatus): Promise<void>;
  toggleGuideCardsPreview(): void;
  openGuideCardModal(mistakeId: number): void;
  closeGuideCardModal(): void;
  syncAfterGuideCardUpdated(): Promise<void>;
}

// --- Private Functional Core ---

// Mutually exclusive activity phase prevents double-tap pickers and overlapping mutations.
type ActivityPhase = "idle" | "picking_photo" | "recording_voice" | "mutating" | "sending";

// Explicit polling mode prevents Mistake Record extraction polling from clobbering tutor edits.
type PollMode = "none" | "ai_draft" | "mistake_extraction";

// Explicit workspace merge policy makes text & Habit Points preservation self-documenting.
type WorkspaceMergeMode = "initial_load" | "draft_replaced" | "side_data_sync" | "confirmed_sent";

interface DailyReportCoreState {
  loading: boolean;
  phase: ActivityPhase;
  pollMode: PollMode;
  generatingRequestInFlight: boolean;
  recordSeconds: number;
  workspace: StaffDailyReportPayload | null;
  report: DailyReportRecord | null;
  isReadonly: boolean;
  isNonInCareReadonly: boolean;
  tutorNotes: string;
  aiHighlight: string;
  aiDetail: string;
  aiAdvice: string;
  mistakeEditorVisible: boolean;
  editingMistake: MistakeRecordItem | null;
  bundledGuideCards: BundledGuideCardEntry[];
  guideCardsExpanded: boolean;
  guideCardModalVisible: boolean;
  guideCardMistake: GuideCardModalTarget | null;
  habitRulesView: HabitPointRuleViewItem[];
  selectedHabitRuleIds: number[];
  selectedHabitPointsTotal: number;
  noticeMessage: string;
  errorMessage: string;
}

const DEFAULT_VOICE_MAX_DURATION_MS = 15000;

const VIEW_STATE_KEYS: ReadonlyArray<keyof DailyReportViewState> = [
  "loading",
  "busy",
  "generating",
  "sending",
  "recording",
  "recordSeconds",
  "workspace",
  "report",
  "isReadonly",
  "isNonInCareReadonly",
  "tutorNotes",
  "aiHighlight",
  "aiDetail",
  "aiAdvice",
  "mistakeEditorVisible",
  "editingMistake",
  "bundledGuideCards",
  "guideCardsExpanded",
  "guideCardModalVisible",
  "guideCardMistake",
  "habitRulesView",
  "selectedHabitRuleIds",
  "selectedHabitPointsTotal",
  "noticeMessage",
  "errorMessage"
];

function createInitialCoreState(): DailyReportCoreState {
  return {
    loading: false,
    phase: "idle",
    pollMode: "none",
    generatingRequestInFlight: false,
    recordSeconds: 0,
    workspace: null,
    report: null,
    isReadonly: false,
    isNonInCareReadonly: false,
    tutorNotes: "",
    aiHighlight: "",
    aiDetail: "",
    aiAdvice: "",
    mistakeEditorVisible: false,
    editingMistake: null,
    bundledGuideCards: [],
    guideCardsExpanded: false,
    guideCardModalVisible: false,
    guideCardMistake: null,
    habitRulesView: [],
    selectedHabitRuleIds: [],
    selectedHabitPointsTotal: 0,
    noticeMessage: "",
    errorMessage: ""
  };
}

function projectView(core: DailyReportCoreState): DailyReportViewState {
  return {
    loading: core.loading,
    // Keep picking_photo out of `busy` so OS photo sheet launch does not flicker disabled buttons
    // while `phase === "picking_photo"` still guards against double-tap re-entrancy.
    busy: core.phase === "mutating" || core.phase === "sending",
    generating: core.generatingRequestInFlight || core.pollMode === "ai_draft",
    sending: core.phase === "sending",
    recording: core.phase === "recording_voice",
    recordSeconds: core.recordSeconds,
    workspace: core.workspace,
    report: core.report,
    isReadonly: core.isReadonly,
    isNonInCareReadonly: core.isNonInCareReadonly,
    tutorNotes: core.tutorNotes,
    aiHighlight: core.aiHighlight,
    aiDetail: core.aiDetail,
    aiAdvice: core.aiAdvice,
    mistakeEditorVisible: core.mistakeEditorVisible,
    editingMistake: core.editingMistake,
    bundledGuideCards: core.bundledGuideCards,
    guideCardsExpanded: core.guideCardsExpanded,
    guideCardModalVisible: core.guideCardModalVisible,
    guideCardMistake: core.guideCardMistake,
    habitRulesView: core.habitRulesView,
    selectedHabitRuleIds: core.selectedHabitRuleIds,
    selectedHabitPointsTotal: core.selectedHabitPointsTotal,
    noticeMessage: core.noticeMessage,
    errorMessage: core.errorMessage
  };
}

function diffView(
  prev: DailyReportViewState,
  next: DailyReportViewState
): Partial<DailyReportViewState> {
  const patch: Partial<DailyReportViewState> = {};
  for (const key of VIEW_STATE_KEYS) {
    if (!Object.is(prev[key], next[key])) {
      (patch as Record<string, unknown>)[key] = next[key];
    }
  }
  return patch;
}

function hasInFlightMistakeExtraction(payload: StaffDailyReportPayload): boolean {
  return (payload.daily_report.photos || []).some((photo) => {
    const status = photo.mistake_extraction?.status;
    return status === "queued" || status === "processing";
  });
}

function resolveDesiredPollMode(payload: StaffDailyReportPayload): PollMode {
  if (payload.daily_report.status === "ai_generating") {
    return "ai_draft";
  }
  if (hasInFlightMistakeExtraction(payload)) {
    return "mistake_extraction";
  }
  return "none";
}

function reconcileHabitRules(
  rules: ReadonlyArray<HabitPointRuleItem>,
  selectedIds: ReadonlyArray<number>
): {
  habitRulesView: HabitPointRuleViewItem[];
  selectedHabitRuleIds: number[];
  selectedHabitPointsTotal: number;
} {
  const selectedSet = new Set(selectedIds);
  const habitRulesView = rules.map((rule) => ({
    ...rule,
    selected: selectedSet.has(rule.id)
  }));
  const selectedHabitRuleIds = habitRulesView.filter((r) => r.selected).map((r) => r.id);
  const selectedHabitPointsTotal = habitRulesView
    .filter((r) => r.selected)
    .reduce((sum, r) => sum + r.points, 0);
  return { habitRulesView, selectedHabitRuleIds, selectedHabitPointsTotal };
}

function reconcileWorkspace(
  core: DailyReportCoreState,
  payload: StaffDailyReportPayload,
  mode: WorkspaceMergeMode
): DailyReportCoreState {
  const report = payload.daily_report;
  const nonInCare = payload.student.lifecycle_status !== "in_care";
  const isReadonly = report.status === "sent" || nonInCare;
  const isNonInCareReadonly = report.status !== "sent" && nonInCare;

  // Preserve in-drawer Habit Points selections across AI draft, template apply, photo/voice
  // actions, and polling; only adopt server selections on initial load or sent state.
  const adoptServerSelection =
    mode === "initial_load" || mode === "confirmed_sent" || report.status === "sent";
  const sourceSelectedIds = adoptServerSelection
    ? report.selected_habit_rule_ids || []
    : core.selectedHabitRuleIds;
  const habitState = reconcileHabitRules(payload.available_habit_rules || [], sourceSelectedIds);

  const preserveDraftText = mode === "side_data_sync";

  return {
    ...core,
    workspace: payload,
    report,
    bundledGuideCards: payload.bundled_guide_cards || [],
    isReadonly,
    isNonInCareReadonly,
    ...habitState,
    tutorNotes: preserveDraftText ? core.tutorNotes : report.tutor_notes || "",
    aiHighlight: preserveDraftText ? core.aiHighlight : report.ai_highlight || "",
    aiDetail: preserveDraftText ? core.aiDetail : report.ai_detail || "",
    aiAdvice: preserveDraftText ? core.aiAdvice : report.ai_advice || ""
  };
}

function reducePollTick(
  core: DailyReportCoreState,
  fresh: StaffDailyReportPayload
): { nextCore: DailyReportCoreState; nextPollMode: PollMode } {
  const wasAiDraftPoll = core.pollMode === "ai_draft";
  const mergeMode: WorkspaceMergeMode = wasAiDraftPoll ? "draft_replaced" : "side_data_sync";
  const nextPollMode = resolveDesiredPollMode(fresh);

  let nextCore = reconcileWorkspace(core, fresh, mergeMode);
  nextCore = {
    ...nextCore,
    pollMode: nextPollMode,
    generatingRequestInFlight: false
  };

  if (wasAiDraftPoll && fresh.daily_report.status === "ready_for_review") {
    nextCore = {
      ...nextCore,
      noticeMessage: "AI 分学段日报草稿已生成，请人工核对并按需微调后点击确认发送。"
    };
  }

  return { nextCore, nextPollMode };
}

function formatConfirmSendNotice(payload: StaffDailyReportPayload): string {
  const award = payload.habit_award;
  const badgeNames = (award?.newly_unlocked_badges || [])
    .map((badge) => `“${badge.name}”`)
    .join("、");
  const releasedGuides = payload.published_guide_card_count || 0;

  let notice = "已人工确认发送！微信服务号模板消息已异步推往全体已绑定家长。";
  if (releasedGuides > 0) {
    notice += ` 同步打包放行 ${releasedGuides} 张防剧透启发式讲题卡（家长端参考答案默认折叠）。`;
  }
  if (award && award.awarded_points > 0) {
    notice += ` 同步原子入账习惯积分 +${award.awarded_points} 分（当前余额 ${award.balance_after} 分）`;
    if (badgeNames) {
      notice += `，新点亮荣誉勋章 ${badgeNames}！`;
    } else {
      notice += "。";
    }
  }
  return notice;
}

function resolveBundledGuideCardMistake(
  core: DailyReportCoreState,
  mistakeId: number,
  effectiveDate: string
): GuideCardModalTarget | null {
  const fromExtracted = (core.report?.extracted_mistakes || []).find((m) => m.id === mistakeId);
  if (fromExtracted) {
    return fromExtracted;
  }
  const fromBundled = core.bundledGuideCards.find((entry) => entry.mistake_id === mistakeId);
  if (!fromBundled) {
    return null;
  }
  return {
    id: fromBundled.mistake_id,
    subject: fromBundled.subject,
    recorded_date: effectiveDate,
    question_summary: fromBundled.question_summary,
    cause_diagnosis: "",
    guide_card: fromBundled.guide_card
  };
}

// --- Imperative Shell ---

export function createDailyReportFlow(
  ports: { backend: DailyReportBackendPort; device: DailyReportDevicePort },
  host: DailyReportHost,
  options?: DailyReportFlowOptions
): DailyReportFlow {
  const now = options?.now ?? (() => new Date());
  const voiceMaxDurationMs =
    typeof options?.voiceMaxDurationMs === "number" && options.voiceMaxDurationMs > 0
      ? options.voiceMaxDurationMs
      : DEFAULT_VOICE_MAX_DURATION_MS;

  const asyncController = new ScopedAsyncController();
  let disposed = false;
  let context: DailyReportContextInput = { visible: false, studentId: 0, reportDate: "" };
  let loadedKey = "";
  let activeVoiceSession: VoiceRecordingSession | null = null;

  let core = createInitialCoreState();
  let view = projectView(core);

  // 读取最新 core 状态，供跨 commit()/await 后安全读取阶段，避免 TypeScript 沿用前置守卫对 core.phase 的 "idle" 窄化
  function getCore(): DailyReportCoreState {
    return core;
  }

  function commit(nextCore: DailyReportCoreState): void {
    core = nextCore;
    const nextView = projectView(nextCore);
    const patch = diffView(view, nextView);
    view = nextView;
    if (!disposed && Object.keys(patch).length > 0) {
      host.render(patch);
    }
  }

  function effectiveDate(): string {
    return context.reportDate || formatIsoDate(now());
  }

  function contextKey(): string {
    return !disposed && context.visible && context.studentId > 0
      ? `${context.studentId}:${effectiveDate()}`
      : "";
  }

  function cancelActiveVoiceSession(): void {
    const session = activeVoiceSession;
    activeVoiceSession = null;
    session?.cancel();
    if (core.phase === "recording_voice" || core.recordSeconds !== 0) {
      commit({
        ...core,
        phase: core.phase === "recording_voice" ? "idle" : core.phase,
        recordSeconds: 0
      });
    }
  }

  function syncPollingForPayload(payload: StaffDailyReportPayload): void {
    const desiredMode = resolveDesiredPollMode(payload);
    if (desiredMode === "none" || !context.visible || disposed) {
      asyncController.stopPolling();
      if (core.pollMode !== "none" || core.generatingRequestInFlight) {
        commit({ ...core, pollMode: "none", generatingRequestInFlight: false });
      }
      return;
    }

    const targetStudentId = context.studentId;
    const targetDate = effectiveDate();
    commit({ ...core, pollMode: desiredMode, generatingRequestInFlight: false });

    asyncController.poll({
      getContextKey: contextKey,
      intervalMs: options?.pollIntervalMs,
      maxAttempts: options?.pollMaxAttempts,
      tick: () => ports.backend.fetchDailyReport(targetStudentId, targetDate),
      shouldContinue: (fresh) => resolveDesiredPollMode(fresh) !== "none",
      onTick: (fresh) => {
        const { nextCore } = reducePollTick(core, fresh);
        commit(nextCore);
      },
      onComplete: () => {
        if (core.pollMode !== "none" || core.generatingRequestInFlight) {
          commit({ ...core, pollMode: "none", generatingRequestInFlight: false });
        }
        if (!disposed) {
          host.notifyUpdated();
        }
      },
      onError: () => {
        commit({ ...core, pollMode: "none", generatingRequestInFlight: false });
      },
      onTimeout: () => {
        commit({
          ...core,
          pollMode: "none",
          generatingRequestInFlight: false,
          noticeMessage: "AI 仍在后台处理中，可点击“重试 AI 生成”或直接套用标准评语模板。"
        });
      }
    });
  }

  async function runBusyAction<T>(
    task: () => Promise<T>,
    onSuccess: (result: T) => void,
    fallbackError: string
  ): Promise<void> {
    await asyncController.run({
      getContextKey: contextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "mutating",
          errorMessage: "",
          noticeMessage: ""
        }),
      task,
      onSuccess,
      onError: (error) =>
        commit({
          ...core,
          errorMessage: formatApiError(error, fallbackError)
        }),
      onFinally: () => {
        if (core.phase === "mutating") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function loadWorkspace(): Promise<void> {
    const studentId = context.studentId;
    if (!studentId || disposed) {
      return;
    }
    const targetDate = effectiveDate();
    await asyncController.run({
      getContextKey: contextKey,
      onStart: () =>
        commit({
          ...core,
          loading: true,
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () => ports.backend.fetchDailyReport(studentId, targetDate),
      onSuccess: (payload) => {
        commit(reconcileWorkspace(core, payload, "initial_load"));
        syncPollingForPayload(payload);
      },
      onError: (error) =>
        commit({
          ...core,
          errorMessage: formatApiError(error, "加载日报工作台失败")
        }),
      onFinally: () => commit({ ...core, loading: false })
    });
  }

  async function syncContext(nextContext: DailyReportContextInput): Promise<void> {
    if (disposed) {
      return;
    }
    context = {
      visible: Boolean(nextContext.visible),
      studentId: Number(nextContext.studentId || 0),
      reportDate: String(nextContext.reportDate || "")
    };

    if (context.visible && context.studentId > 0) {
      const nextKey = `${context.studentId}:${effectiveDate()}`;
      if (loadedKey === nextKey) {
        return;
      }
      loadedKey = nextKey;
      cancelActiveVoiceSession();
      asyncController.dispose();
      commit({
        ...core,
        phase: "idle",
        pollMode: "none",
        generatingRequestInFlight: false,
        recordSeconds: 0,
        mistakeEditorVisible: false,
        editingMistake: null,
        guideCardsExpanded: false,
        guideCardModalVisible: false,
        guideCardMistake: null
      });
      await loadWorkspace();
      return;
    }

    if (!context.visible) {
      loadedKey = "";
      cancelActiveVoiceSession();
      asyncController.dispose();
      commit({
        ...core,
        loading: false,
        phase: "idle",
        pollMode: "none",
        generatingRequestInFlight: false,
        recordSeconds: 0,
        mistakeEditorVisible: false,
        editingMistake: null,
        bundledGuideCards: [],
        guideCardsExpanded: false,
        guideCardModalVisible: false,
        guideCardMistake: null
      });
    }
  }

  function close(): void {
    if (disposed) {
      return;
    }
    cancelActiveVoiceSession();
    asyncController.dispose();
    if (core.phase !== "idle" || core.pollMode !== "none" || core.generatingRequestInFlight) {
      commit({
        ...core,
        phase: "idle",
        pollMode: "none",
        generatingRequestInFlight: false,
        recordSeconds: 0
      });
    }
    host.requestClose();
  }

  function dispose(): void {
    disposed = true;
    loadedKey = "";
    const session = activeVoiceSession;
    activeVoiceSession = null;
    session?.cancel();
    asyncController.dispose();
  }

  async function previewPhoto(currentUrl: string): Promise<void> {
    if (disposed) {
      return;
    }
    await ports.device.previewImages(
      (core.report?.photos || []).map((photo) => photo.signed_url),
      currentUrl
    );
  }

  async function addPhoto(): Promise<void> {
    const studentId = context.studentId;
    const targetDate = effectiveDate();
    const expectedKey = contextKey();
    if (!expectedKey || !studentId || core.phase !== "idle" || core.isReadonly) {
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
    if (picked.status !== "picked" || contextKey() !== expectedKey) {
      return;
    }

    await runBusyAction(
      () =>
        ports.backend.uploadPhoto(studentId, {
          report_date: targetDate,
          filePath: picked.filePath
        }),
      (payload) => {
        commit({
          ...reconcileWorkspace(core, payload, "side_data_sync"),
          noticeMessage: "作业照片已加密保存，可按需点亮“设为书写样本”或“含错题”。"
        });
        syncPollingForPayload(payload);
        host.notifyUpdated();
      },
      "上传照片失败，请重试"
    );
  }

  async function togglePhotoFlag(photoId: number, flag: DailyReportPhotoFlag): Promise<void> {
    const studentId = context.studentId;
    if (!photoId || !studentId || core.isReadonly || core.phase !== "idle") {
      return;
    }
    // Derive toggle target from authoritative flow state rather than WXML DOM attributes.
    const targetPhoto = (core.report?.photos || []).find((photo) => photo.id === photoId);
    if (!targetPhoto) {
      return;
    }
    const body =
      flag === "is_handwriting_sample"
        ? { is_handwriting_sample: !targetPhoto.is_handwriting_sample }
        : { contains_mistake: !targetPhoto.contains_mistake };

    await runBusyAction(
      () => ports.backend.updatePhotoFlags(studentId, photoId, body),
      (payload) => {
        commit(reconcileWorkspace(core, payload, "side_data_sync"));
        syncPollingForPayload(payload);
      },
      "更新照片标记失败"
    );
  }

  async function removePhoto(photoId: number): Promise<void> {
    const studentId = context.studentId;
    if (!photoId || !studentId || core.isReadonly || core.phase !== "idle") {
      return;
    }
    await runBusyAction(
      () => ports.backend.deletePhoto(studentId, photoId),
      (payload) => {
        commit(reconcileWorkspace(core, payload, "side_data_sync"));
        syncPollingForPayload(payload);
      },
      "移除照片失败"
    );
  }

  async function startVoiceRecording(): Promise<void> {
    const studentId = context.studentId;
    const targetDate = effectiveDate();
    const expectedKey = contextKey();
    if (!expectedKey || !studentId || core.phase !== "idle" || core.isReadonly) {
      return;
    }

    commit({
      ...core,
      phase: "recording_voice",
      recordSeconds: 0,
      errorMessage: "",
      noticeMessage: ""
    });

    const session = ports.device.startVoiceRecording({
      maxDurationMs: voiceMaxDurationMs,
      format: "mp3",
      onTick: (recordSeconds) => {
        if (!disposed && activeVoiceSession === session && core.phase === "recording_voice") {
          commit({ ...core, recordSeconds });
        }
      }
    });
    activeVoiceSession = session;

    const outcome = await session.result;
    if (activeVoiceSession === session) {
      activeVoiceSession = null;
    }
    // 通过 getCore() 读取录音结束后的最新状态，避免沿用前置守卫对 core.phase 的 "idle" 窄化
    const latestAfterRecord = getCore();
    if (latestAfterRecord.phase === "recording_voice" || latestAfterRecord.recordSeconds !== 0) {
      commit({
        ...latestAfterRecord,
        phase: latestAfterRecord.phase === "recording_voice" ? "idle" : latestAfterRecord.phase,
        recordSeconds: 0
      });
    }

    if (disposed || outcome.status === "cancelled") {
      return;
    }
    if (outcome.status !== "recorded") {
      commit({
        ...core,
        errorMessage:
          outcome.status === "permission_denied"
            ? "未获得麦克风权限，请前往设置开启或直接在下方输入简短要点。"
            : "麦克风录音暂不可用，请检查权限或直接在下方输入简短要点。"
      });
      return;
    }
    if (contextKey() !== expectedKey) {
      return;
    }

    await runBusyAction(
      () =>
        ports.backend.uploadVoice(studentId, {
          report_date: targetDate,
          filePath: outcome.filePath
        }),
      (payload) => {
        commit({
          ...reconcileWorkspace(core, payload, "side_data_sync"),
          noticeMessage: "口语点评语音已私有保存，点击“AI 生成分学段草稿”自动转写润色。"
        });
        syncPollingForPayload(payload);
      },
      "上传语音失败，可改为直接输入要点"
    );
  }

  function stopVoiceRecording(): void {
    if (core.phase !== "recording_voice") {
      return;
    }
    activeVoiceSession?.stop();
  }

  function cancelVoiceRecording(): void {
    if (core.phase !== "recording_voice") {
      return;
    }
    cancelActiveVoiceSession();
  }

  function setDraftField(field: DailyReportDraftField, value: string): void {
    if (disposed || core.isReadonly) {
      return;
    }
    commit({
      ...core,
      [field]: value,
      errorMessage: ""
    });
  }

  async function generateDraft(): Promise<void> {
    const studentId = context.studentId;
    if (!studentId || core.isReadonly || core.phase !== "idle") {
      return;
    }
    const targetDate = effectiveDate();
    const tutorNotes = core.tutorNotes;

    await asyncController.run({
      getContextKey: contextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "mutating",
          generatingRequestInFlight: true,
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () =>
        ports.backend.generateDraft(studentId, {
          report_date: targetDate,
          tutor_notes: tutorNotes
        }),
      onSuccess: (payload) => {
        let nextCore = {
          ...reconcileWorkspace(core, payload, "draft_replaced"),
          generatingRequestInFlight: false
        };
        if (payload.daily_report.status === "ai_generating") {
          nextCore = {
            ...nextCore,
            noticeMessage: "后台正在转写语音并生成分学段日报草稿，请稍候..."
          };
          commit(nextCore);
          syncPollingForPayload(payload);
          return;
        }
        if (payload.daily_report.status === "ready_for_review") {
          nextCore = {
            ...nextCore,
            noticeMessage: "AI 分学段日报草稿已生成，请人工核对并按需微调后点击确认发送。"
          };
        }
        commit(nextCore);
        syncPollingForPayload(payload);
        host.notifyUpdated();
      },
      onError: (error) =>
        commit({
          ...core,
          generatingRequestInFlight: false,
          errorMessage: formatApiError(error, "生成日报草稿失败，请套用标准模板")
        }),
      onFinally: () => {
        if (core.phase === "mutating") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function applyStandardTemplate(): Promise<void> {
    const studentId = context.studentId;
    if (!studentId || core.isReadonly || core.phase !== "idle") {
      return;
    }
    const targetDate = effectiveDate();
    await runBusyAction(
      () => ports.backend.applyStandardTemplate(studentId, targetDate),
      (payload) => {
        commit({
          ...reconcileWorkspace(core, payload, "draft_replaced"),
          generatingRequestInFlight: false,
          noticeMessage: "已一键填入本学段标准评语模板，可微调后直接确认发送。"
        });
        syncPollingForPayload(payload);
        host.notifyUpdated();
      },
      "填入标准模板失败"
    );
  }

  function toggleHabitRule(ruleId: number): void {
    if (disposed || !ruleId || core.isReadonly || core.phase !== "idle") {
      return;
    }
    const rules = core.workspace?.available_habit_rules || [];
    const currentSet = new Set(core.selectedHabitRuleIds);
    if (currentSet.has(ruleId)) {
      currentSet.delete(ruleId);
    } else {
      currentSet.add(ruleId);
    }
    const habitState = reconcileHabitRules(rules, Array.from(currentSet));
    commit({ ...core, ...habitState });
  }

  async function confirmSend(): Promise<void> {
    const studentId = context.studentId;
    if (!studentId || core.isReadonly || core.phase !== "idle") {
      return;
    }
    const highlight = core.aiHighlight.trim();
    const detail = core.aiDetail.trim();
    const advice = core.aiAdvice.trim();
    if (!highlight || !detail) {
      commit({
        ...core,
        errorMessage: "请先完善“今日亮点”与“分科辅导详情”后再确认发送"
      });
      return;
    }

    const targetDate = effectiveDate();
    const habitRuleIds = core.selectedHabitRuleIds;

    await asyncController.run({
      getContextKey: contextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "sending",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () =>
        ports.backend.confirmSend(studentId, {
          report_date: targetDate,
          ai_highlight: highlight,
          ai_detail: detail,
          ai_advice: advice,
          habit_rule_ids: habitRuleIds
        }),
      onSuccess: (payload) => {
        commit({
          ...reconcileWorkspace(core, payload, "confirmed_sent"),
          noticeMessage: formatConfirmSendNotice(payload)
        });
        syncPollingForPayload(payload);
        host.notifyUpdated();
      },
      onError: (error) =>
        commit({
          ...core,
          errorMessage: formatApiError(error, "发送每日学情日报失败")
        }),
      onFinally: () => {
        if (core.phase === "sending") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  function shareSentReport(): void {
    if (disposed) {
      return;
    }
    // Snapshot share_card BEFORE closing so the high-z-index drawer tears down cleanly first.
    const shareCard = core.workspace?.share_card;
    if (!shareCard) {
      return;
    }
    const payload = buildDailyReportSharePayload(shareCard);
    close();
    host.openShare(payload);
  }

  function openMistakeEditor(mistakeId: number): void {
    if (disposed || !mistakeId || core.isNonInCareReadonly) {
      return;
    }
    const target = (core.report?.extracted_mistakes || []).find((m) => m.id === mistakeId);
    if (!target) {
      return;
    }
    commit({
      ...core,
      mistakeEditorVisible: true,
      editingMistake: target,
      errorMessage: ""
    });
  }

  function closeMistakeEditor(): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      mistakeEditorVisible: false,
      editingMistake: null
    });
  }

  async function syncAfterMistakeSaved(): Promise<void> {
    commit({
      ...core,
      mistakeEditorVisible: false,
      editingMistake: null
    });
    const studentId = context.studentId;
    if (!studentId || disposed) {
      return;
    }
    const targetDate = effectiveDate();
    await runBusyAction(
      () => ports.backend.fetchDailyReport(studentId, targetDate),
      (fresh) => {
        commit({
          ...reconcileWorkspace(core, fresh, "side_data_sync"),
          noticeMessage: "已同步修正本份日报关联的错题记录。"
        });
        syncPollingForPayload(fresh);
      },
      "刷新日报错题记录失败"
    );
  }

  async function advanceMistakeStatus(
    mistakeId: number,
    nextStatus: MistakeStatus
  ): Promise<void> {
    const studentId = context.studentId;
    if (
      !mistakeId ||
      !nextStatus ||
      !studentId ||
      core.isNonInCareReadonly ||
      core.phase !== "idle"
    ) {
      return;
    }
    const targetDate = effectiveDate();
    await runBusyAction(
      async () => {
        const { mistake } = await ports.backend.updateMistakeStatus(
          studentId,
          mistakeId,
          nextStatus
        );
        const fresh = await ports.backend.fetchDailyReport(studentId, targetDate);
        return { mistake, fresh };
      },
      ({ mistake, fresh }) => {
        commit({
          ...reconcileWorkspace(core, fresh, "side_data_sync"),
          noticeMessage: `已将该错题状态更新为“${mistake.status_label}”。`
        });
        syncPollingForPayload(fresh);
      },
      "推进错题状态失败"
    );
  }

  function toggleGuideCardsPreview(): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      guideCardsExpanded: !core.guideCardsExpanded
    });
  }

  function openGuideCardModal(mistakeId: number): void {
    if (disposed || !mistakeId) {
      return;
    }
    const targetMistake = resolveBundledGuideCardMistake(core, mistakeId, effectiveDate());
    if (!targetMistake) {
      return;
    }
    commit({
      ...core,
      guideCardModalVisible: true,
      guideCardMistake: targetMistake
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
    const studentId = context.studentId;
    if (!studentId || disposed) {
      return;
    }
    const targetDate = effectiveDate();
    await runBusyAction(
      () => ports.backend.fetchDailyReport(studentId, targetDate),
      (fresh) => {
        commit({
          ...reconcileWorkspace(core, fresh, "side_data_sync"),
          noticeMessage: "已更新讲题卡微调内容，确认发送日报时将随单一并放行。"
        });
        syncPollingForPayload(fresh);
      },
      "刷新讲题卡预览失败"
    );
  }

  return {
    getState: () => view,
    syncContext,
    close,
    dispose,
    addPhoto,
    togglePhotoFlag,
    removePhoto,
    previewPhoto,
    startVoiceRecording,
    stopVoiceRecording,
    cancelVoiceRecording,
    setDraftField,
    generateDraft,
    applyStandardTemplate,
    toggleHabitRule,
    confirmSend,
    shareSentReport,
    openMistakeEditor,
    closeMistakeEditor,
    syncAfterMistakeSaved,
    advanceMistakeStatus,
    toggleGuideCardsPreview,
    openGuideCardModal,
    closeGuideCardModal,
    syncAfterGuideCardUpdated
  };
}
