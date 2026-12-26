// Thin WeChat Mini Program component shell for the Tutor Mistake Book & Spaced Review panel.
// All student-switch guards, auto-preselect/prioritization, photo picking locks, and silent
// AI extraction polling live in modules/tutor-mistakes-flow.ts.

import { mountWechatTutorMistakesFlow } from "../../adapters/tutor-mistakes-wechat";
import {
  EMPTY_REVIEW_QUEUE,
  MistakeCardView,
  MistakeSheetAction,
  TutorMistakesFlow
} from "../../modules/tutor-mistakes-flow";
import {
  GuideCardModalTarget,
  MistakeExtractionItem,
  MistakeRecordItem,
  MistakeReviewOutcome,
  MistakeReviewSettlementSummary,
  MistakeStatus,
  MistakeSummary,
  StudentReviewQueueSummary
} from "../../types/mistake";
import { PracticeSheetItem } from "../../types/practice-sheet";
import { StudentItem } from "../../types/student";
import { MISTAKE_STATUS_FILTER_OPTIONS, MISTAKE_SUBJECT_FILTER_OPTIONS } from "../../utils/mistakes";

const SHEET_ACTIONS: ReadonlySet<string> = new Set<MistakeSheetAction>([
  "edit",
  "review_passed",
  "review_failed",
  "preview_photo"
]);

function parseSheetAction(raw: unknown): MistakeSheetAction | null {
  const value = String(raw || "");
  return SHEET_ACTIONS.has(value) ? (value as MistakeSheetAction) : null;
}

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
    guideCardMistake: null as GuideCardModalTarget | null,
    mistakeSheetVisible: false,
    activeSheetMistake: null as MistakeCardView | null
  },

  observers: {
    refreshNonce() {
      void this.flow()?.bootstrapStudents();
    }
  },

  lifetimes: {
    attached() {
      const host = this as unknown as { _flow?: TutorMistakesFlow };
      host._flow = mountWechatTutorMistakesFlow(this);
      void host._flow.bootstrapStudents();
    },
    detached() {
      const host = this as unknown as { _flow?: TutorMistakesFlow };
      host._flow?.dispose();
      host._flow = undefined;
    }
  },

  methods: {
    flow(): TutorMistakesFlow | undefined {
      return (this as unknown as { _flow?: TutorMistakesFlow })._flow;
    },

    onSelectStudent(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.selectStudent(Number(event.currentTarget.dataset.id || 0));
    },

    onSelectSubjectFilter(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.selectSubjectFilter(String(event.currentTarget.dataset.key || ""));
    },

    onSelectStatusFilter(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.selectStatusFilter(String(event.currentTarget.dataset.key || ""));
    },

    onToggleSelectMistake(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.toggleSelectMistake(Number(event.currentTarget.dataset.id || 0));
    },

    onUploadMistakePhoto() {
      void this.flow()?.uploadMistakePhoto();
    },

    onRetryExtraction(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.retryExtraction(Number(event.currentTarget.dataset.id || 0));
    },

    onAdvanceStatus(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const nextStatus = String(event.currentTarget.dataset.nextStatus || "") as MistakeStatus;
      if (mistakeId && nextStatus) {
        void this.flow()?.advanceStatus(mistakeId, nextStatus);
      }
    },

    onRecordManualReview(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const outcome = String(event.currentTarget.dataset.outcome || "") as MistakeReviewOutcome;
      if (mistakeId && (outcome === "passed" || outcome === "failed")) {
        void this.flow()?.recordManualReview(mistakeId, outcome);
      }
    },

    onOpenManualCreate(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.openManualCreate(
        Number(event.currentTarget.dataset.extractionId || 0),
        String(event.currentTarget.dataset.photoUrl || "")
      );
    },

    onOpenEditMistake(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.openEditMistake(Number(event.currentTarget.dataset.id || 0));
    },

    onOpenMistakeSheet(event: WechatMiniprogram.TouchEvent) {
      this.flow()?.openMistakeSheet(Number(event.currentTarget.dataset.id || 0));
    },

    onCloseMistakeSheet() {
      this.flow()?.closeMistakeSheet();
    },

    onTapMistakeSheetAction(event: WechatMiniprogram.TouchEvent) {
      const action = parseSheetAction(event.currentTarget.dataset.action);
      if (action) {
        void this.flow()?.handleMistakeSheetAction(action);
      }
    },

    onCloseEditor() {
      this.flow()?.closeEditor();
    },

    onOpenGuideCard(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.openGuideCard(Number(event.currentTarget.dataset.id || 0));
    },

    onCloseGuideCardModal() {
      this.flow()?.closeGuideCardModal();
    },

    onGuideCardUpdated() {
      void this.flow()?.handleGuideCardUpdated();
    },

    onMistakeEditorSaved(event: WechatMiniprogram.CustomEvent<{ mode?: string }>) {
      const mode = event.detail?.mode === "create" ? "create" : "edit";
      void this.flow()?.handleMistakeEditorSaved(mode);
    },

    onPreviewPhoto(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.previewPhoto(String(event.currentTarget.dataset.url || ""));
    },

    onOpenPracticeSheetExport() {
      this.flow()?.openPracticeSheetExport();
    },

    onExportDueReviewSheet() {
      this.flow()?.exportDueReviewSheet();
    },

    onOpenExistingPracticeSheet(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.openExistingPracticeSheet(Number(event.currentTarget.dataset.id || 0));
    },

    onClosePracticeModal() {
      this.flow()?.closePracticeModal();
    },

    onPracticeModalUpdated() {
      void this.flow()?.handlePracticeModalUpdated();
    },

    onPracticeModalMastered(event: WechatMiniprogram.CustomEvent<{ masteredCount?: number }>) {
      void this.flow()?.handlePracticeModalMastered(Number(event.detail?.masteredCount || 0));
    },

    onPracticeModalSettled(
      event: WechatMiniprogram.CustomEvent<{
        summary?: MistakeReviewSettlementSummary;
        idempotentReplay?: boolean;
      }>
    ) {
      void this.flow()?.handlePracticeModalSettled({
        summary: event.detail?.summary,
        idempotentReplay: event.detail?.idempotentReplay
      });
    }
  }
});
