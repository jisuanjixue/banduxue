// Thin WeChat Mini Program component shell for the A4 Practice Sheet modal.
// All reverse-tick settlement rules, idempotency key lifecycle, generation polling,
// and PDF printing coordination live in modules/practice-sheet-flow.ts.

import { mountWechatPracticeSheetFlow } from "../../adapters/practice-sheet-wechat";
import {
  PRACTICE_SHEET_QUESTION_COUNT_OPTIONS,
  PracticeSheetFlow,
  SettlementMistakeRow
} from "../../modules/practice-sheet-flow";
import { GuideCardModalTarget } from "../../types/mistake";
import { PracticeSheetItem, PracticeSheetSourceMistake } from "../../types/practice-sheet";

Component({
  properties: {
    visible: {
      type: Boolean,
      value: false
    },
    studentId: {
      type: Number,
      value: 0
    },
    studentName: {
      type: String,
      value: ""
    },
    studentGrade: {
      type: Number,
      value: 3
    },
    selectedMistakeIds: {
      type: Array,
      value: [] as number[]
    },
    initialSheetId: {
      type: Number,
      value: 0
    }
  },

  data: {
    questionCountOptions: PRACTICE_SHEET_QUESTION_COUNT_OPTIONS,
    questionCount: 6,
    loading: false,
    busy: false,
    downloadingPdf: false,
    publishingSheet: false,
    settling: false,
    isSettled: false,
    sheet: null as PracticeSheetItem | null,
    guideCardsExpanded: false,
    guideCardModalVisible: false,
    guideCardMistake: null as GuideCardModalTarget | null,
    bundledGuideRows: [] as PracticeSheetSourceMistake[],
    failedIdsMap: {} as Record<number, boolean>,
    settlementRows: [] as SettlementMistakeRow[],
    passCount: 0,
    failedCount: 0,
    pendingIdempotencyKey: "",
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    attached() {
      const host = this as unknown as { _flow?: PracticeSheetFlow };
      host._flow = mountWechatPracticeSheetFlow(this);
      void host._flow.syncContext({
        visible: this.properties.visible,
        studentId: this.properties.studentId,
        selectedMistakeIds: (this.properties.selectedMistakeIds || []) as number[],
        initialSheetId: this.properties.initialSheetId
      });
    },
    detached() {
      const host = this as unknown as { _flow?: PracticeSheetFlow };
      host._flow?.dispose();
      host._flow = undefined;
    }
  },

  observers: {
    "visible, initialSheetId"(visible: boolean, initialSheetId: number) {
      void this.flow()?.syncContext({
        visible,
        studentId: this.properties.studentId,
        selectedMistakeIds: (this.properties.selectedMistakeIds || []) as number[],
        initialSheetId
      });
    }
  },

  methods: {
    flow(): PracticeSheetFlow | undefined {
      return (this as unknown as { _flow?: PracticeSheetFlow })._flow;
    },

    onPickQuestionCount(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.pickQuestionCount(Number(event.currentTarget.dataset.count || 6));
    },

    onGenerateSheet() {
      void this.flow()?.generateSheet();
    },

    onRetrySheet() {
      void this.flow()?.retrySheet();
    },

    onManualRefresh() {
      void this.flow()?.refreshSheet();
    },

    onToggleFailedMistake(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.toggleFailedMistake(Number(event.currentTarget.dataset.id || 0));
    },

    onOpenPdfForPrint() {
      void this.flow()?.openPdfForPrint();
    },

    onSettleReviews() {
      void this.flow()?.settleReviews();
    },

    onToggleGuideCardsPreview() {
      this.flow()?.toggleGuideCardsPreview();
    },

    onOpenGuideCardModal(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.openGuideCardModal(Number(event.currentTarget.dataset.id || 0));
    },

    onCloseGuideCardModal() {
      this.flow()?.closeGuideCardModal();
    },

    onGuideCardUpdated() {
      void this.flow()?.syncAfterGuideCardUpdated();
    },

    onConfirmPublishSheet() {
      void this.flow()?.confirmPublishSheet();
    },

    onClose() {
      this.flow()?.close();
    }
  }
});
