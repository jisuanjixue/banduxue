import { ApiClient } from "../../services/api";
import {
  MistakeExtractionItem,
  MistakeRecordItem,
  MistakeReviewOutcome,
  MistakeReviewSettlementSummary,
  MistakeStatus,
  MistakeSummary,
  StaffMistakesPayload,
  StudentReviewQueueSummary
} from "../../types/mistake";
import { PracticeSheetItem } from "../../types/practice-sheet";
import { StudentItem } from "../../types/student";
import { getTodayIsoDate } from "../../utils/date";
import {
  formatReviewSettlementNotice,
  MAX_PRACTICE_SHEET_MISTAKES,
  MISTAKE_STATUS_FILTER_OPTIONS,
  MISTAKE_SUBJECT_FILTER_OPTIONS,
  previewSinglePhoto,
  prioritizePracticeMistakeIds
} from "../../utils/mistakes";
import {
  formatApiError,
  getComponentAsyncController,
  getComponentRequestGuard
} from "../../utils/request-guard";

interface MistakeCardView extends MistakeRecordItem {
  selected: boolean;
}

const EMPTY_REVIEW_QUEUE: StudentReviewQueueSummary = {
  as_of_date: "",
  due_total_count: 0,
  due_today_count: 0,
  overdue_count: 0,
  upcoming_count: 0,
  max_overdue_days: 0,
  preselected_review_mistake_ids: []
};

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    loadingStudents: false,
    loadingMistakes: false,
    busy: false,
    students: [] as StudentItem[],
    selectedStudentId: 0,
    selectedStudent: null as StudentItem | null,
    subjectFilterOptions: MISTAKE_SUBJECT_FILTER_OPTIONS,
    statusOptions: MISTAKE_STATUS_FILTER_OPTIONS,
    selectedSubject: "",
    selectedStatus: "",
    summary: {
      total_count: 0,
      pending_count: 0,
      corrected_count: 0,
      mastered_count: 0
    } as MistakeSummary,
    reviewQueue: { ...EMPTY_REVIEW_QUEUE } as StudentReviewQueueSummary,
    hasAutoPreselectedForStudent: false,
    activeExtractions: [] as MistakeExtractionItem[],
    practiceSheets: [] as PracticeSheetItem[],
    mistakes: [] as MistakeCardView[],
    selectedIdsMap: {} as Record<number, boolean>,
    selectedMistakeIds: [] as number[],
    selectedCount: 0,
    practiceModalVisible: false,
    practiceModalSheetId: 0,
    noticeMessage: "",
    errorMessage: "",
    editorVisible: false,
    editorMode: "create" as "create" | "edit",
    editingMistake: null as MistakeRecordItem | null,
    editingExtractionId: 0,
    editingPhotoUrl: "",
    guideCardModalVisible: false,
    guideCardMistake: null as MistakeRecordItem | null,
    mistakeSheetVisible: false,
    activeSheetMistake: null as MistakeCardView | null
  },

  observers: {
    refreshNonce() {
      this.bootstrapStudents();
    }
  },

  lifetimes: {
    attached() {
      this.bootstrapStudents();
    },
    detached() {
      getComponentRequestGuard(this, "_bootstrapGuard").invalidate();
      getComponentAsyncController(this).dispose();
    }
  },

  methods: {
    studentContextKey(): string {
      return this.data.selectedStudentId > 0 ? String(this.data.selectedStudentId) : "";
    },

    hasInFlightExtractions(extractions: MistakeExtractionItem[]): boolean {
      return (extractions || []).some(
        (ext) => ext.status === "queued" || ext.status === "processing"
      );
    },

    applyMistakesPayload(payload: StaffMistakesPayload, practiceSheets?: PracticeSheetItem[]) {
      const reviewQueue: StudentReviewQueueSummary = payload.review_queue || {
        ...EMPTY_REVIEW_QUEUE
      };
      const preselectedIds = reviewQueue.preselected_review_mistake_ids || [];
      const selectedMap: Record<number, boolean> = { ...this.data.selectedIdsMap };
      let hasAutoPreselected = this.data.hasAutoPreselectedForStudent;

      // Auto-preselect due/overdue review mistakes on first load for the active student
      // without overriding subsequent manual tutor checkbox adjustments.
      if (!hasAutoPreselected && preselectedIds.length > 0 && Object.keys(selectedMap).length === 0) {
        for (const id of preselectedIds.slice(0, MAX_PRACTICE_SHEET_MISTAKES)) {
          selectedMap[id] = true;
        }
        hasAutoPreselected = true;
      }

      // Auto-unselect any visible mistake that has transitioned to `mastered` while preserving off-filter selections.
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

      const patch: Record<string, unknown> = {
        summary: payload.summary,
        reviewQueue,
        hasAutoPreselectedForStudent: hasAutoPreselected,
        activeExtractions: payload.active_extractions || [],
        mistakes: views,
        mistakeSheetVisible: false,
        activeSheetMistake: null,
        selectedIdsMap: selectedMap,
        selectedMistakeIds,
        selectedCount: selectedMistakeIds.length
      };
      if (practiceSheets !== undefined) {
        patch.practiceSheets = practiceSheets;
      }
      this.setData(patch);
    },

    async bootstrapStudents() {
      const guard = getComponentRequestGuard(this, "_bootstrapGuard");
      const token = guard.next();
      this.setData({ loadingStudents: true, errorMessage: "" });

      try {
        const { students } = await ApiClient.fetchTutorStudents({ lifecycle_status: "in_care" });
        if (!guard.isCurrent(token)) {
          return;
        }
        const currentId = this.data.selectedStudentId;
        const chosen = students.find((s) => s.id === currentId) || students[0] || null;
        this.setData({
          students,
          selectedStudentId: chosen ? chosen.id : 0,
          selectedStudent: chosen
        });
        if (chosen) {
          this.loadStudentMistakes(chosen.id);
        } else {
          getComponentAsyncController(this).dispose();
          this.setData({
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
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载学员名单失败，请稍后重试")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loadingStudents: false });
        }
      }
    },

    async loadStudentMistakes(studentId?: number, options: { silent?: boolean } = {}) {
      const targetId = studentId ?? this.data.selectedStudentId;
      if (!targetId) {
        return;
      }
      await getComponentAsyncController(this).run({
        getContextKey: () => this.studentContextKey(),
        onStart: () => {
          if (!options.silent) {
            this.setData({ loadingMistakes: true, errorMessage: "" });
          }
        },
        task: () =>
          Promise.all([
            ApiClient.fetchStaffStudentMistakes(targetId, {
              subject: this.data.selectedSubject || undefined,
              status: this.data.selectedStatus || undefined
            }),
            ApiClient.fetchStaffPracticeSheets(targetId)
          ]),
        onSuccess: ([payload, sheetsPayload]) => {
          this.applyMistakesPayload(payload, sheetsPayload.practice_sheets || []);
          if (this.hasInFlightExtractions(payload.active_extractions || [])) {
            this.scheduleExtractionPoll(targetId);
          }
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "加载学员错题本失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ loadingMistakes: false })
      });
    },

    scheduleExtractionPoll(studentId: number) {
      // Bounded silent polling fetches ONLY mistakes/extractions—skipping redundant practice sheet reloads.
      getComponentAsyncController(this).poll({
        getContextKey: () => this.studentContextKey(),
        tick: () =>
          ApiClient.fetchStaffStudentMistakes(studentId, {
            subject: this.data.selectedSubject || undefined,
            status: this.data.selectedStatus || undefined
          }),
        shouldContinue: (payload) => this.hasInFlightExtractions(payload.active_extractions || []),
        onTick: (payload) => {
          this.applyMistakesPayload(payload);
        },
        onTimeout: () => {
          this.setData({
            noticeMessage: "AI 错题识题仍在后台排队处理，可稍后点击切换或手动刷新查看最新结果。"
          });
        }
      });
    },

    onSelectStudent(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      if (!id || id === this.data.selectedStudentId) {
        return;
      }
      getComponentAsyncController(this).stopPolling();
      const chosen = this.data.students.find((s) => s.id === id) || null;
      this.setData({
        selectedStudentId: id,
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
      this.loadStudentMistakes(id);
    },

    onSelectSubjectFilter(event: WechatMiniprogram.BaseEvent) {
      const key = String(event.currentTarget.dataset.key || "");
      if (key === this.data.selectedSubject) {
        return;
      }
      this.setData({ selectedSubject: key });
      this.loadStudentMistakes();
    },

    onSelectStatusFilter(event: WechatMiniprogram.BaseEvent) {
      const key = String(event.currentTarget.dataset.key || "");
      if (key === this.data.selectedStatus) {
        return;
      }
      this.setData({ selectedStatus: key });
      this.loadStudentMistakes();
    },

    onToggleSelectMistake(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      if (!id) {
        return;
      }
      const target = this.data.mistakes.find((item) => item.id === id);
      if (target && target.status === "mastered") {
        this.setData({
          noticeMessage: "该错题已处于“巩固已通关”状态，仅“待订正”或“当场已订正”的薄弱错题可勾选导出巩固卷。"
        });
        return;
      }
      const nextMap: Record<number, boolean> = { ...this.data.selectedIdsMap };
      if (nextMap[id]) {
        delete nextMap[id];
      } else {
        nextMap[id] = true;
      }
      const nextMistakes = this.data.mistakes.map((item) =>
        item.id === id ? { ...item, selected: Boolean(nextMap[id]) } : item
      );
      const rawSelectedIds = Object.keys(nextMap)
        .filter((key) => Boolean(nextMap[Number(key)]))
        .map((key) => Number(key));
      const dueIds = this.data.reviewQueue?.preselected_review_mistake_ids || [];
      const selectedMistakeIds =
        rawSelectedIds.length > 0
          ? prioritizePracticeMistakeIds(rawSelectedIds, dueIds, rawSelectedIds.length)
          : [];
      this.setData({
        selectedIdsMap: nextMap,
        hasAutoPreselectedForStudent: true,
        mistakes: nextMistakes,
        selectedMistakeIds,
        selectedCount: selectedMistakeIds.length,
        errorMessage: ""
      });
    },

    onUploadMistakePhoto() {
      const studentId = this.data.selectedStudentId;
      if (!studentId || this.data.busy) {
        return;
      }
      wx.chooseMedia({
        count: 1,
        mediaType: ["image"],
        sourceType: ["camera", "album"],
        sizeType: ["compressed"],
        success: async (res) => {
          const tempFilePath = res.tempFiles?.[0]?.tempFilePath;
          if (!tempFilePath || this.data.selectedStudentId !== studentId) {
            return;
          }
          await getComponentAsyncController(this).run({
            getContextKey: () => this.studentContextKey(),
            onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
            task: async () => {
              const result = await ApiClient.uploadMistakeExtractionPhoto(studentId, {
                filePath: tempFilePath,
                recorded_date: getTodayIsoDate()
              });
              const fresh = await ApiClient.fetchStaffStudentMistakes(studentId, {
                subject: this.data.selectedSubject || undefined,
                status: this.data.selectedStatus || undefined
              });
              return { extraction: result.extraction, fresh };
            },
            onSuccess: ({ extraction, fresh }) => {
              this.applyMistakesPayload(fresh);
              if (extraction.status === "succeeded") {
                this.setData({
                  noticeMessage: `AI 已从照片自动切分并入库 ${extraction.extracted_count} 道错题记录。`
                });
              } else if (extraction.status === "queued" || extraction.status === "processing") {
                this.setData({ noticeMessage: "含错题作业原图已加密上传，后台 AI 正在切分识题..." });
              } else {
                this.setData({
                  noticeMessage: extraction.error_message || "未识别出有效错题，可一键重试或手动补录。"
                });
              }
              if (this.hasInFlightExtractions(fresh.active_extractions || [])) {
                this.scheduleExtractionPoll(studentId);
              }
            },
            onError: (error) => {
              this.setData({ errorMessage: formatApiError(error, "上传作业原图失败，请重试") });
            },
            onFinally: () => this.setData({ busy: false })
          });
        }
      });
    },

    async onRetryExtraction(event: WechatMiniprogram.BaseEvent) {
      const extractionId = Number(event.currentTarget.dataset.id || 0);
      const studentId = this.data.selectedStudentId;
      if (!extractionId || !studentId || this.data.busy) {
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.studentContextKey(),
        onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
        task: async () => {
          const result = await ApiClient.retryMistakeExtraction(studentId, extractionId);
          const fresh = await ApiClient.fetchStaffStudentMistakes(studentId, {
            subject: this.data.selectedSubject || undefined,
            status: this.data.selectedStatus || undefined
          });
          return { extraction: result.extraction, fresh };
        },
        onSuccess: ({ extraction, fresh }) => {
          this.applyMistakesPayload(fresh);
          this.setData({
            noticeMessage:
              extraction.status === "succeeded"
                ? `重试识别成功，已自动切分并入库 ${extraction.extracted_count} 道错题记录。`
                : extraction.error_message || "已重新提交 AI 视觉识题，请稍候查看结果。"
          });
          if (this.hasInFlightExtractions(fresh.active_extractions || [])) {
            this.scheduleExtractionPoll(studentId);
          }
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "重试识别失败，请改为手动补录")
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    async onAdvanceStatus(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const nextStatus = String(event.currentTarget.dataset.nextStatus || "") as MistakeStatus;
      const studentId = this.data.selectedStudentId;
      if (!mistakeId || !nextStatus || !studentId || this.data.busy) {
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.studentContextKey(),
        onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
        task: async () => {
          const { mistake } = await ApiClient.updateStaffMistakeStatus(studentId, mistakeId, nextStatus);
          const fresh = await ApiClient.fetchStaffStudentMistakes(studentId, {
            subject: this.data.selectedSubject || undefined,
            status: this.data.selectedStatus || undefined
          });
          return { mistake, fresh };
        },
        onSuccess: ({ mistake, fresh }) => {
          this.applyMistakesPayload(fresh);
          this.setData({
            noticeMessage: `已将该错题状态更新为“${mistake.status_label}”。`
          });
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "更新错题状态失败，请重试")
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    // Single-mistake manual review pass/fail entrypoint for active review-queue mistakes.
    onRecordManualReview(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const outcome = String(event.currentTarget.dataset.outcome || "") as MistakeReviewOutcome;
      this.recordManualReviewById(mistakeId, outcome);
    },

    async recordManualReviewById(mistakeId: number, outcome: MistakeReviewOutcome) {
      const studentId = this.data.selectedStudentId;
      if (!mistakeId || (outcome !== "passed" && outcome !== "failed") || !studentId || this.data.busy) {
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.studentContextKey(),
        onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
        task: async () => {
          const { mistake } = await ApiClient.recordStaffMistakeReview(studentId, mistakeId, {
            outcome,
            review_date: getTodayIsoDate()
          });
          const [fresh, sheetsPayload] = await Promise.all([
            ApiClient.fetchStaffStudentMistakes(studentId, {
              subject: this.data.selectedSubject || undefined,
              status: this.data.selectedStatus || undefined
            }),
            ApiClient.fetchStaffPracticeSheets(studentId)
          ]);
          return { mistake, fresh, practiceSheets: sheetsPayload.practice_sheets || [] };
        },
        onSuccess: ({ mistake, fresh, practiceSheets }) => {
          this.applyMistakesPayload(fresh, practiceSheets);
          const nextNotice =
            outcome === "failed"
              ? "已记录单题复测仍错，回流“待订正”并留存复测重试证据。"
              : mistake.status === "mastered"
                ? "已通过 21 天复测验证，该错题正式晋级“巩固已通关”。"
                : `单题复测通过，已推进至“${mistake.review_stage_label || mistake.status_label}”${mistake.next_review_on ? `（计划 ${mistake.next_review_on}）` : ""}。`;
          this.setData({ noticeMessage: nextNotice });
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "记录单题复测结果失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    onOpenManualCreate(event: WechatMiniprogram.BaseEvent) {
      const extractionId = Number(event.currentTarget.dataset.extractionId || 0);
      const photoUrl = String(event.currentTarget.dataset.photoUrl || "");
      this.setData({
        editorVisible: true,
        editorMode: "create",
        editingMistake: null,
        editingExtractionId: extractionId,
        editingPhotoUrl: photoUrl
      });
    },

    onOpenEditMistake(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      this.openEditMistakeById(mistakeId);
    },

    openEditMistakeById(mistakeId: number) {
      const item = this.data.mistakes.find((m) => m.id === mistakeId);
      if (!item) {
        return;
      }
      this.setData({
        editorVisible: true,
        editorMode: "edit",
        editingMistake: item,
        editingExtractionId: 0,
        editingPhotoUrl: item.source_photo?.signed_url || ""
      });
    },

    onOpenMistakeSheet(event: WechatMiniprogram.TouchEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.mistakes.find((m) => m.id === mistakeId) || null;
      if (!item) {
        return;
      }
      this.setData({
        activeSheetMistake: item,
        mistakeSheetVisible: true
      });
    },

    onCloseMistakeSheet() {
      this.setData({ mistakeSheetVisible: false });
    },

    onTapMistakeSheetAction(event: WechatMiniprogram.TouchEvent) {
      const action = String(event.currentTarget.dataset.action || "");
      const item = this.data.activeSheetMistake;
      if (!item) {
        return;
      }
      this.setData({ mistakeSheetVisible: false });

      if (action === "edit") {
        this.openEditMistakeById(item.id);
        return;
      }
      if (action === "review_passed") {
        this.recordManualReviewById(item.id, "passed");
        return;
      }
      if (action === "review_failed") {
        this.recordManualReviewById(item.id, "failed");
        return;
      }
      if (action === "preview_photo") {
        previewSinglePhoto(item.source_photo?.signed_url || "");
      }
    },

    onCloseEditor() {
      this.setData({ editorVisible: false, editingMistake: null });
    },

    onOpenGuideCard(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.mistakes.find((m) => m.id === mistakeId);
      if (!item) {
        return;
      }
      this.setData({
        guideCardModalVisible: true,
        guideCardMistake: item,
        errorMessage: "",
        noticeMessage: ""
      });
    },

    onCloseGuideCardModal() {
      this.setData({ guideCardModalVisible: false, guideCardMistake: null });
    },

    onGuideCardUpdated() {
      this.loadStudentMistakes(this.data.selectedStudentId, { silent: true });
    },

    onMistakeEditorSaved(event: WechatMiniprogram.CustomEvent<{ mode?: string }>) {
      const mode = event.detail?.mode === "create" ? "create" : "edit";
      this.setData({
        editorVisible: false,
        editingMistake: null,
        noticeMessage:
          mode === "create"
            ? "已手动补录错题记录并归入该学员个人错题本。"
            : "已保存错题记录修正内容与最新掌握状态。"
      });
      this.loadStudentMistakes(this.data.selectedStudentId, { silent: true });
    },

    onPreviewPhoto(event: WechatMiniprogram.BaseEvent) {
      previewSinglePhoto(String(event.currentTarget.dataset.url || ""));
    },

    onOpenPracticeSheetExport() {
      const dueIds = this.data.reviewQueue?.preselected_review_mistake_ids || [];
      let selectedIds = this.data.selectedMistakeIds;

      // If no mistakes are manually checked yet, auto-preselect due/overdue review items (capped at 10).
      if (selectedIds.length === 0 && dueIds.length > 0) {
        this.onExportDueReviewSheet();
        return;
      }

      if (selectedIds.length === 0) {
        this.setData({
          errorMessage: "请先勾选左侧 1 至 10 条错题记录，再导出 A4 巩固练习卷。",
          noticeMessage: ""
        });
        return;
      }
      if (selectedIds.length > MAX_PRACTICE_SHEET_MISTAKES) {
        this.setData({
          errorMessage: "单份巩固练习卷最多关联 10 条错题记录，请适当取消多余勾选。",
          noticeMessage: ""
        });
        return;
      }

      selectedIds = prioritizePracticeMistakeIds(selectedIds, dueIds, MAX_PRACTICE_SHEET_MISTAKES);
      this.setData({
        selectedMistakeIds: selectedIds,
        errorMessage: "",
        noticeMessage: "",
        practiceModalSheetId: 0,
        practiceModalVisible: true
      });
    },

    // One-tap banner action: pins and preselects due/overdue review mistakes (capped at 10)
    // and opens the A4 Practice Sheet modal immediately.
    onExportDueReviewSheet() {
      const dueIds = (this.data.reviewQueue?.preselected_review_mistake_ids || []).slice(
        0,
        MAX_PRACTICE_SHEET_MISTAKES
      );
      if (dueIds.length === 0) {
        this.setData({
          noticeMessage: "当前暂无到期复测错题，可手动勾选下方错题导出巩固练习卷。"
        });
        return;
      }

      const nextMap: Record<number, boolean> = {};
      for (const id of dueIds) {
        nextMap[id] = true;
      }
      const nextMistakes = this.data.mistakes.map((item) => ({
        ...item,
        selected: item.status !== "mastered" && Boolean(nextMap[item.id])
      }));

      this.setData({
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
    },

    onOpenExistingPracticeSheet(event: WechatMiniprogram.BaseEvent) {
      const sheetId = Number(event.currentTarget.dataset.id || 0);
      if (!sheetId) {
        return;
      }
      this.setData({
        errorMessage: "",
        noticeMessage: "",
        practiceModalSheetId: sheetId,
        practiceModalVisible: true
      });
    },

    onClosePracticeModal() {
      this.setData({ practiceModalVisible: false });
    },

    onPracticeModalUpdated() {
      this.loadStudentMistakes(this.data.selectedStudentId, { silent: true });
    },

    onPracticeModalMastered(event: WechatMiniprogram.CustomEvent<{ masteredCount?: number }>) {
      const count = Number(event.detail?.masteredCount || 0);
      this.setData({
        hasAutoPreselectedForStudent: false,
        selectedIdsMap: {},
        selectedMistakeIds: [],
        selectedCount: 0,
        noticeMessage:
          count > 0
            ? `已批量将 ${count} 道错题记录更新为“巩固已通关”。`
            : "已更新关联错题记录为“巩固已通关”。"
      });
      this.loadStudentMistakes(this.data.selectedStudentId, { silent: true });
    },

    onPracticeModalSettled(
      event: WechatMiniprogram.CustomEvent<{
        summary?: MistakeReviewSettlementSummary;
        idempotentReplay?: boolean;
      }>
    ) {
      const summary = event.detail?.summary;
      const notice = summary
        ? formatReviewSettlementNotice(summary, Boolean(event.detail?.idempotentReplay))
        : "已完成本份巩固练习卷的反向勾错复测结算。";
      this.setData({
        hasAutoPreselectedForStudent: false,
        selectedIdsMap: {},
        selectedMistakeIds: [],
        selectedCount: 0,
        noticeMessage: notice
      });
      this.loadStudentMistakes(this.data.selectedStudentId, { silent: true });
    }
  }
});
