// Deep headless module for the Tutor School Class Homework List panel (日校班级作业清单).
// Adds class/date concurrency guards across manual add, AI OCR photo parse, draft save,
// and delete confirmation, while preserving the strict `content_safety_rejected` contract
// and concurrent-safe `mode: "append"` draft persistence.

import { WechatDevicePort } from "../adapters/wechat-device";
import { ApiRequestError } from "../services/http";
import {
  AddHomeworkItemPayload,
  HomeworkDraftItem,
  HomeworkItemRecord,
  HomeworkSchoolClassSummary,
  HomeworkSource,
  ParseHomeworkPhotoPayload,
  SyncedStudentBrief,
  TutorSchoolHomeworkPayload
} from "../types/homework";
import { formatIsoDate } from "../utils/date";
import { FeedbackGateway } from "../utils/feedback";
import {
  CUSTOM_ESTIMATE_PRESETS,
  DEFAULT_SUBJECT_PRESETS,
  subjectBadgeClass
} from "../utils/homework";
import { formatApiError, RequestGuard, ScopedAsyncController } from "../utils/request-guard";

export interface HomeworkRowView extends HomeworkItemRecord {
  subjectTagClass: string;
}

export type HomeworkPanelSection = "class" | "student";

// 1:1 view projection for components/tutor-homework-panel/index.wxml bindings.
export interface SchoolHomeworkViewState {
  activeSection: HomeworkPanelSection;
  homeworkDate: string;
  schoolClasses: HomeworkSchoolClassSummary[];
  schoolClassLabels: string[];
  selectedClassIndex: number;
  selectedClassLabel: string;
  selectedClass: HomeworkSchoolClassSummary | null;
  syncedCount: number;
  syncedStudents: SyncedStudentBrief[];
  items: HomeworkRowView[];
  subjectPresets: string[];
  minutePresets: number[];
  loading: boolean;
  parsingPhoto: boolean;
  submitting: boolean;
  showManualForm: boolean;
  manualSubject: string;
  manualTitle: string;
  manualMinutes: number;
  manualError: string;
  draftItems: HomeworkDraftItem[];
  draftSourceMediaAssetId: number | null;
  draftError: string;
  aiFallbackMessage: string;
  noticeMessage: string;
  errorMessage: string;
  studentBoardSyncNonce: number;
}

// Remote-but-owned Seam: 5 Rails 8 School Homework List endpoints.
export interface SchoolHomeworkBackendPort {
  fetchSchoolHomeworkLists(params: {
    school_class_id?: number;
    date?: string;
  }): Promise<TutorSchoolHomeworkPayload>;
  addSchoolHomeworkItem(payload: {
    school_class_id: number;
    homework_date: string;
    subject: string;
    title: string;
    estimated_minutes: number;
  }): Promise<AddHomeworkItemPayload>;
  parseHomeworkNoticePhoto(params: {
    school_class_id: number;
    homework_date: string;
    filePath: string;
  }): Promise<ParseHomeworkPhotoPayload>;
  saveSchoolHomeworkList(payload: {
    school_class_id: number;
    homework_date: string;
    source_media_asset_id: number | null;
    mode: "append";
    items: Array<{
      subject: string;
      title: string;
      estimated_minutes: number;
      source?: HomeworkSource;
    }>;
  }): Promise<TutorSchoolHomeworkPayload>;
  deleteSchoolHomeworkItem(itemId: number): Promise<TutorSchoolHomeworkPayload>;
}

// Narrow Device & Feedback seams.
export type SchoolHomeworkDevicePort = Pick<WechatDevicePort, "pickImage">;
export type SchoolHomeworkFeedbackPort = Pick<FeedbackGateway, "showConfirm">;

export interface SchoolHomeworkHost {
  render(patch: Partial<SchoolHomeworkViewState>): void;
}

export interface SchoolHomeworkFlowOptions {
  now?: () => Date;
  nextDraftId?: () => string;
}

export interface SchoolHomeworkFlow {
  getState(): Readonly<SchoolHomeworkViewState>;
  bootstrap(): Promise<void>;
  handleRefreshNonce(refreshNonce: number): Promise<void>;
  switchSection(section: HomeworkPanelSection): void;
  selectSchoolClassByIndex(index: number): Promise<void>;
  toggleManualForm(): void;
  setManualSubject(subject: string): void;
  setManualTitle(title: string): void;
  setManualMinutes(minutes: number): void;
  submitManualItem(): Promise<void>;
  pickAndParsePhoto(): Promise<void>;
  updateDraftSubject(index: number, subject: string): void;
  updateDraftTitle(index: number, title: string): void;
  updateDraftMinutes(index: number, minutes: number): void;
  removeDraftItem(index: number): void;
  addEmptyDraftItem(): void;
  discardDraft(): void;
  confirmDraftSave(): Promise<void>;
  deleteItem(itemId: number, title: string): Promise<void>;
  dispose(): void;
}

// --- Private Functional Core ---

// Mutually exclusive phase prevents double-tap pickers, confirm races, and class-switch overlap.
type ActivityPhase = "idle" | "picking_photo" | "parsing_photo" | "prompting" | "submitting";

interface SchoolHomeworkCoreState {
  activeSection: HomeworkPanelSection;
  homeworkDate: string;
  schoolClasses: HomeworkSchoolClassSummary[];
  schoolClassLabels: string[];
  selectedClassIndex: number;
  selectedClassLabel: string;
  selectedClass: HomeworkSchoolClassSummary | null;
  syncedCount: number;
  syncedStudents: SyncedStudentBrief[];
  items: HomeworkRowView[];
  subjectPresets: string[];
  loading: boolean;
  phase: ActivityPhase;
  showManualForm: boolean;
  manualSubject: string;
  manualTitle: string;
  manualMinutes: number;
  manualError: string;
  draftItems: HomeworkDraftItem[];
  draftSourceMediaAssetId: number | null;
  draftError: string;
  aiFallbackMessage: string;
  noticeMessage: string;
  errorMessage: string;
  studentBoardSyncNonce: number;
}

const VIEW_STATE_KEYS: ReadonlyArray<keyof SchoolHomeworkViewState> = [
  "activeSection",
  "homeworkDate",
  "schoolClasses",
  "schoolClassLabels",
  "selectedClassIndex",
  "selectedClassLabel",
  "selectedClass",
  "syncedCount",
  "syncedStudents",
  "items",
  "subjectPresets",
  "minutePresets",
  "loading",
  "parsingPhoto",
  "submitting",
  "showManualForm",
  "manualSubject",
  "manualTitle",
  "manualMinutes",
  "manualError",
  "draftItems",
  "draftSourceMediaAssetId",
  "draftError",
  "aiFallbackMessage",
  "noticeMessage",
  "errorMessage",
  "studentBoardSyncNonce"
];

function createInitialCoreState(initialDate: string): SchoolHomeworkCoreState {
  return {
    activeSection: "class",
    homeworkDate: initialDate,
    schoolClasses: [],
    schoolClassLabels: [],
    selectedClassIndex: 0,
    selectedClassLabel: "请选择日校班级",
    selectedClass: null,
    syncedCount: 0,
    syncedStudents: [],
    items: [],
    subjectPresets: DEFAULT_SUBJECT_PRESETS,
    loading: false,
    phase: "idle",
    showManualForm: false,
    manualSubject: "数学",
    manualTitle: "",
    manualMinutes: 20,
    manualError: "",
    draftItems: [],
    draftSourceMediaAssetId: null,
    draftError: "",
    aiFallbackMessage: "",
    noticeMessage: "",
    errorMessage: "",
    studentBoardSyncNonce: 0
  };
}

function projectView(core: SchoolHomeworkCoreState): SchoolHomeworkViewState {
  return {
    activeSection: core.activeSection,
    homeworkDate: core.homeworkDate,
    schoolClasses: core.schoolClasses,
    schoolClassLabels: core.schoolClassLabels,
    selectedClassIndex: core.selectedClassIndex,
    selectedClassLabel: core.selectedClassLabel,
    selectedClass: core.selectedClass,
    syncedCount: core.syncedCount,
    syncedStudents: core.syncedStudents,
    items: core.items,
    subjectPresets: core.subjectPresets,
    minutePresets: CUSTOM_ESTIMATE_PRESETS,
    loading: core.loading,
    parsingPhoto: core.phase === "parsing_photo",
    submitting: core.phase === "submitting",
    showManualForm: core.showManualForm,
    manualSubject: core.manualSubject,
    manualTitle: core.manualTitle,
    manualMinutes: core.manualMinutes,
    manualError: core.manualError,
    draftItems: core.draftItems,
    draftSourceMediaAssetId: core.draftSourceMediaAssetId,
    draftError: core.draftError,
    aiFallbackMessage: core.aiFallbackMessage,
    noticeMessage: core.noticeMessage,
    errorMessage: core.errorMessage,
    studentBoardSyncNonce: core.studentBoardSyncNonce
  };
}

function diffView(
  prev: SchoolHomeworkViewState,
  next: SchoolHomeworkViewState
): Partial<SchoolHomeworkViewState> {
  const patch: Partial<SchoolHomeworkViewState> = {};
  for (const key of VIEW_STATE_KEYS) {
    if (!Object.is(prev[key], next[key])) {
      (patch as Record<string, unknown>)[key] = next[key];
    }
  }
  return patch;
}

function reconcileSchoolHomeworkPayload(
  core: SchoolHomeworkCoreState,
  payload: TutorSchoolHomeworkPayload
): SchoolHomeworkCoreState {
  const classes = payload.school_classes || [];
  const selected = payload.selected_school_class || null;
  const selectedIdx = selected ? Math.max(0, classes.findIndex((c) => c.id === selected.id)) : 0;
  const labels = classes.map(
    (c) => `${c.full_name}（${c.synced_in_care_students_count}位在托）`
  );
  const rawItems = payload.homework_list?.items || [];
  const decorated: HomeworkRowView[] = rawItems.map((item) => ({
    ...item,
    subjectTagClass: subjectBadgeClass(item.subject)
  }));

  return {
    ...core,
    homeworkDate: payload.homework_date,
    schoolClasses: classes,
    schoolClassLabels: labels,
    selectedClassIndex: selectedIdx,
    selectedClassLabel: selected ? labels[selectedIdx] || selected.full_name : "暂无可用日校班级",
    selectedClass: selected,
    syncedCount: payload.synced_in_care_students_count || 0,
    syncedStudents: payload.synced_students || [],
    items: decorated,
    subjectPresets:
      payload.subject_presets && payload.subject_presets.length > 0
        ? payload.subject_presets
        : DEFAULT_SUBJECT_PRESETS
  };
}

// --- Imperative Shell ---

export function createSchoolHomeworkFlow(
  ports: {
    backend: SchoolHomeworkBackendPort;
    device: SchoolHomeworkDevicePort;
    feedback: SchoolHomeworkFeedbackPort;
  },
  host: SchoolHomeworkHost,
  options?: SchoolHomeworkFlowOptions
): SchoolHomeworkFlow {
  const now = options?.now ?? (() => new Date());
  let localDraftSeq = 0;
  const createDraftId =
    options?.nextDraftId ??
    (() => {
      localDraftSeq += 1;
      return `draft_${now().getTime()}_${localDraftSeq}`;
    });

  const listGuard = new RequestGuard();
  const mutationController = new ScopedAsyncController();

  let disposed = false;
  let lastRefreshNonce = 0;
  let core = createInitialCoreState(formatIsoDate(now()));
  let view = projectView(core);

  // 读取最新 core 状态，供跨 commit()/await 后安全读取阶段，避免 TypeScript 沿用前置守卫对 core.phase 的 "idle" 窄化
  function getCore(): SchoolHomeworkCoreState {
    return core;
  }

  function commit(nextCore: SchoolHomeworkCoreState): void {
    core = nextCore;
    const nextView = projectView(nextCore);
    const patch = diffView(view, nextView);
    view = nextView;
    if (!disposed && Object.keys(patch).length > 0) {
      host.render(patch);
    }
  }

  function classContextKey(): string {
    return !disposed && core.selectedClass
      ? `${core.selectedClass.id}:${core.homeworkDate}`
      : "";
  }

  async function loadHomeworkList(schoolClassId?: number): Promise<void> {
    if (disposed) {
      return;
    }
    const token = listGuard.next();
    commit({ ...core, loading: true, errorMessage: "" });
    try {
      const payload = await ports.backend.fetchSchoolHomeworkLists({
        school_class_id: schoolClassId,
        date: core.homeworkDate
      });
      if (disposed || !listGuard.isCurrent(token)) {
        return;
      }
      commit(reconcileSchoolHomeworkPayload(core, payload));
    } catch (error) {
      if (disposed || !listGuard.isCurrent(token)) {
        return;
      }
      commit({
        ...core,
        errorMessage: formatApiError(error, "加载学校作业清单失败")
      });
    } finally {
      if (!disposed && listGuard.isCurrent(token) && core.loading) {
        commit({ ...core, loading: false });
      }
    }
  }

  async function bootstrap(): Promise<void> {
    await loadHomeworkList();
  }

  async function handleRefreshNonce(refreshNonce: number): Promise<void> {
    if (disposed || refreshNonce <= 0 || refreshNonce === lastRefreshNonce) {
      return;
    }
    lastRefreshNonce = refreshNonce;
    commit({ ...core, studentBoardSyncNonce: core.studentBoardSyncNonce + 1 });
    await loadHomeworkList(core.selectedClass?.id);
  }

  function switchSection(section: HomeworkPanelSection): void {
    if (disposed || (section !== "class" && section !== "student")) {
      return;
    }
    commit({ ...core, activeSection: section });
  }

  async function selectSchoolClassByIndex(index: number): Promise<void> {
    if (disposed || core.phase !== "idle") {
      return;
    }
    const target = core.schoolClasses[index];
    if (!target) {
      return;
    }
    mutationController.dispose();
    commit({
      ...core,
      draftItems: [],
      draftSourceMediaAssetId: null,
      draftError: "",
      aiFallbackMessage: "",
      noticeMessage: "",
      manualError: ""
    });
    await loadHomeworkList(target.id);
  }

  function toggleManualForm(): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      showManualForm: !core.showManualForm,
      manualError: "",
      noticeMessage: ""
    });
  }

  function setManualSubject(subject: string): void {
    if (disposed) {
      return;
    }
    commit({ ...core, manualSubject: subject || "数学", manualError: "" });
  }

  function setManualTitle(title: string): void {
    if (disposed) {
      return;
    }
    commit({ ...core, manualTitle: title, manualError: "" });
  }

  function setManualMinutes(minutes: number): void {
    if (disposed) {
      return;
    }
    commit({ ...core, manualMinutes: minutes || 20 });
  }

  async function submitManualItem(): Promise<void> {
    const selected = core.selectedClass;
    if (!selected || core.phase !== "idle" || !classContextKey()) {
      return;
    }

    const title = core.manualTitle.trim();
    if (!title) {
      commit({ ...core, manualError: "请先输入具体作业内容" });
      return;
    }
    const subject = core.manualSubject;
    const estimatedMinutes = core.manualMinutes;

    await mutationController.run({
      getContextKey: classContextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "submitting",
          manualError: "",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () =>
        ports.backend.addSchoolHomeworkItem({
          school_class_id: selected.id,
          homework_date: core.homeworkDate,
          subject,
          title,
          estimated_minutes: estimatedMinutes
        }),
      onSuccess: (payload) => {
        commit({
          ...reconcileSchoolHomeworkPayload(core, payload),
          manualTitle: "",
          showManualForm: false,
          aiFallbackMessage: "",
          studentBoardSyncNonce: core.studentBoardSyncNonce + 1,
          noticeMessage: `已添加【${subject}】作业，并自动同步给同班 ${payload.synced_in_care_students_count} 位在托学员。`
        });
      },
      onError: (error) => {
        commit({
          ...core,
          manualError: error instanceof ApiRequestError ? error.message : "保存作业条目失败，请重试"
        });
      },
      onFinally: () => {
        if (core.phase === "submitting") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function pickAndParsePhoto(): Promise<void> {
    const selected = core.selectedClass;
    const expectedKey = classContextKey();
    if (!selected || !expectedKey || core.phase !== "idle") {
      return;
    }

    // Lock phase before invoking native picker to prevent double-tap races.
    commit({ ...core, phase: "picking_photo" });
    const picked = await ports.device.pickImage();
    // 通过 getCore() 读取选图结束后的最新状态，仅在仍持有 picking_photo 锁时释放回 idle
    const latestAfterPick = getCore();
    if (latestAfterPick.phase === "picking_photo") {
      commit({ ...latestAfterPick, phase: "idle" });
    }
    if (picked.status !== "picked" || classContextKey() !== expectedKey) {
      return;
    }

    const schoolClassId = selected.id;
    const homeworkDate = core.homeworkDate;

    await mutationController.run({
      getContextKey: classContextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "parsing_photo",
          aiFallbackMessage: "",
          draftError: "",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () =>
        ports.backend.parseHomeworkNoticePhoto({
          school_class_id: schoolClassId,
          homework_date: homeworkDate,
          filePath: picked.filePath
        }),
      onSuccess: (result) => {
        if (result.fallback_to_manual || result.ai_status === "ai_fallback") {
          commit({
            ...core,
            aiFallbackMessage: result.message || "AI 识图超时或失败，已无缝切换为手动快捷添加。",
            showManualForm: true,
            draftItems: [],
            draftSourceMediaAssetId: result.source_media_asset_id
          });
          return;
        }

        const drafts: HomeworkDraftItem[] = (result.draft_items || []).map((entry) => ({
          localId: createDraftId(),
          subject: entry.subject,
          title: entry.title,
          estimated_minutes: entry.estimated_minutes || 20,
          source: "ai_ocr"
        }));

        commit({
          ...core,
          draftItems: drafts,
          draftSourceMediaAssetId: result.source_media_asset_id,
          draftError: "",
          noticeMessage: result.message || `已识别 ${drafts.length} 条作业草稿，请核对后确认保存。`
        });
      },
      onError: (error) => {
        // Hard compliance contract: content safety rejections MUST block cleanly in errorMessage
        // and NEVER downgrade silently into the manual form.
        if (error instanceof ApiRequestError && error.code === "content_safety_rejected") {
          commit({ ...core, errorMessage: error.message });
          return;
        }
        commit({
          ...core,
          aiFallbackMessage:
            error instanceof ApiRequestError
              ? `${error.message}，已为您切换为手动快捷添加。`
              : "AI 识图连接异常，已为您切换为手动快捷添加。",
          showManualForm: true
        });
      },
      onFinally: () => {
        if (core.phase === "parsing_photo") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  function patchDraftItem(index: number, patch: Partial<HomeworkDraftItem>): void {
    if (disposed || !core.draftItems[index]) {
      return;
    }
    const next = core.draftItems.slice();
    next[index] = { ...next[index], ...patch };
    commit({ ...core, draftItems: next, draftError: "" });
  }

  function updateDraftSubject(index: number, subject: string): void {
    patchDraftItem(index, { subject: subject || "其他" });
  }

  function updateDraftTitle(index: number, title: string): void {
    patchDraftItem(index, { title });
  }

  function updateDraftMinutes(index: number, minutes: number): void {
    patchDraftItem(index, { estimated_minutes: minutes || 20 });
  }

  function removeDraftItem(index: number): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      draftItems: core.draftItems.filter((_, i) => i !== index),
      draftError: ""
    });
  }

  function addEmptyDraftItem(): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      draftItems: core.draftItems.concat({
        localId: createDraftId(),
        subject: "数学",
        title: "",
        estimated_minutes: 20,
        source: "manual"
      }),
      draftError: ""
    });
  }

  function discardDraft(): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      draftItems: [],
      draftSourceMediaAssetId: null,
      draftError: "",
      noticeMessage: ""
    });
  }

  async function confirmDraftSave(): Promise<void> {
    const selected = core.selectedClass;
    if (!selected || core.phase !== "idle" || !classContextKey()) {
      return;
    }

    const cleaned = core.draftItems
      .map((d) => ({
        subject: d.subject.trim() || "其他",
        title: d.title.trim(),
        estimated_minutes: d.estimated_minutes || 20,
        source: d.source
      }))
      .filter((d) => d.title.length > 0);

    if (cleaned.length === 0) {
      commit({ ...core, draftError: "请至少保留一条非空作业内容后再确认保存" });
      return;
    }

    const sourceMediaAssetId = core.draftSourceMediaAssetId;

    await mutationController.run({
      getContextKey: classContextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "submitting",
          draftError: "",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () =>
        // Always append confirmed AI draft items so concurrently added entries by other tutors are preserved.
        ports.backend.saveSchoolHomeworkList({
          school_class_id: selected.id,
          homework_date: core.homeworkDate,
          source_media_asset_id: sourceMediaAssetId,
          mode: "append",
          items: cleaned
        }),
      onSuccess: (payload) => {
        commit({
          ...reconcileSchoolHomeworkPayload(core, payload),
          draftItems: [],
          draftSourceMediaAssetId: null,
          draftError: "",
          aiFallbackMessage: "",
          studentBoardSyncNonce: core.studentBoardSyncNonce + 1,
          noticeMessage: `已保存 ${cleaned.length} 条学校作业，同班 ${payload.synced_in_care_students_count} 位在托学员已自动同步。`
        });
      },
      onError: (error) => {
        commit({
          ...core,
          draftError: error instanceof ApiRequestError ? error.message : "保存作业草稿失败，请重试"
        });
      },
      onFinally: () => {
        if (core.phase === "submitting") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  async function deleteItem(itemId: number, title: string): Promise<void> {
    const expectedKey = classContextKey();
    if (!itemId || !expectedKey || core.phase !== "idle") {
      return;
    }

    commit({ ...core, phase: "prompting" });
    const confirmed = await ports.feedback.showConfirm({
      title: "确认移除该条作业？",
      content: `移除“${title}”后，同日校班级所有在托学员的今日清单将同步移除该条。`,
      confirmText: "确认移除",
      destructive: true
    });
    // 通过 getCore() 读取确认框返回后的最新状态，仅在仍处于 prompting 阶段时恢复 idle
    const latestAfterConfirm = getCore();
    if (latestAfterConfirm.phase === "prompting") {
      commit({ ...latestAfterConfirm, phase: "idle" });
    }
    if (!confirmed || classContextKey() !== expectedKey) {
      return;
    }

    await mutationController.run({
      getContextKey: classContextKey,
      onStart: () =>
        commit({
          ...core,
          phase: "submitting",
          errorMessage: "",
          noticeMessage: ""
        }),
      task: () => ports.backend.deleteSchoolHomeworkItem(itemId),
      onSuccess: (payload) => {
        commit({
          ...reconcileSchoolHomeworkPayload(core, payload),
          studentBoardSyncNonce: core.studentBoardSyncNonce + 1,
          noticeMessage: "已从当日学校作业清单移除该条目。"
        });
      },
      onError: (error) => {
        commit({
          ...core,
          errorMessage: formatApiError(error, "移除失败，请重试")
        });
      },
      onFinally: () => {
        if (core.phase === "submitting") {
          commit({ ...core, phase: "idle" });
        }
      }
    });
  }

  function dispose(): void {
    disposed = true;
    listGuard.invalidate();
    mutationController.dispose();
  }

  return {
    getState: () => view,
    bootstrap,
    handleRefreshNonce,
    switchSection,
    selectSchoolClassByIndex,
    toggleManualForm,
    setManualSubject,
    setManualTitle,
    setManualMinutes,
    submitManualItem,
    pickAndParsePhoto,
    updateDraftSubject,
    updateDraftTitle,
    updateDraftMinutes,
    removeDraftItem,
    addEmptyDraftItem,
    discardDraft,
    confirmDraftSave,
    deleteItem,
    dispose
  };
}
