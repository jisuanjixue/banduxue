import { ApiClient } from "../../services/api";
import { MistakeRecordItem } from "../../types/mistake";
import { PracticeSheetItem, PracticeSheetSourceMistake } from "../../types/practice-sheet";
import { getTodayIsoDate } from "../../utils/date";
import {
  formatReviewSettlementNotice,
  generateReviewIdempotencyKey
} from "../../utils/mistakes";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

const QUESTION_COUNT_OPTIONS = [5, 6, 7, 8, 9, 10];

interface SettlementMistakeRow extends PracticeSheetSourceMistake {
  isMastered: boolean;
  flaggedFailed: boolean;
  outcomeLabel: string;
}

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
    questionCountOptions: QUESTION_COUNT_OPTIONS,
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
    guideCardMistake: null as MistakeRecordItem | null,
    bundledGuideRows: [] as PracticeSheetSourceMistake[],
    failedIdsMap: {} as Record<number, boolean>,
    settlementRows: [] as SettlementMistakeRow[],
    passCount: 0,
    failedCount: 0,
    pendingIdempotencyKey: "",
    noticeMessage: "",
    errorMessage: ""
  },

  observers: {
    "visible, initialSheetId"(visible: boolean, initialSheetId: number) {
      const self = this as unknown as { _openedKey?: string };
      if (!visible) {
        self._openedKey = "";
        getComponentAsyncController(this).dispose();
        this.setData({
          loading: false,
          busy: false,
          downloadingPdf: false,
          publishingSheet: false,
          settling: false,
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
      const nextKey = `${this.properties.studentId}:${initialSheetId}:${(this.properties.selectedMistakeIds || []).join(",")}`;
      if (self._openedKey === nextKey) {
        return;
      }
      self._openedKey = nextKey;
      this.setData({
        noticeMessage: "",
        errorMessage: "",
        questionCount: 6,
        isSettled: false,
        failedIdsMap: {},
        settlementRows: [],
        passCount: 0,
        failedCount: 0,
        pendingIdempotencyKey: ""
      });

      if (initialSheetId > 0) {
        this.loadSheetDetail(initialSheetId);
      } else {
        getComponentAsyncController(this).stopPolling();
        this.setData({ sheet: null });
      }
    }
  },

  lifetimes: {
    detached() {
      getComponentAsyncController(this).dispose();
    }
  },

  methods: {
    contextKey(): string {
      return this.properties.visible && this.properties.studentId > 0
        ? String(this.properties.studentId)
        : "";
    },

    // Synchronizes the reverse-tick settlement rows and live pass/fail counters from a PracticeSheet payload.
    // Once `sheet.latest_review_batch` is present, locks the settlement view to read-only settled summary mode.
    syncSheetState(
      sheet: PracticeSheetItem | null,
      options: { resetSelection?: boolean; failedIdsMap?: Record<number, boolean> } = {}
    ) {
      const sourceMistakes = sheet?.source_mistakes || [];
      const isSettled = Boolean(sheet?.latest_review_batch);
      const baseMap: Record<number, boolean> =
        options.resetSelection || isSettled
          ? {}
          : { ...(options.failedIdsMap ?? this.data.failedIdsMap) };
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
      const patch: Record<string, unknown> = {
        sheet,
        isSettled,
        bundledGuideRows,
        failedIdsMap: cleanMap,
        settlementRows,
        passCount,
        failedCount
      };
      if (options.resetSelection || isSettled) {
        patch.pendingIdempotencyKey = "";
      }
      this.setData(patch);
    },

    schedulePoll(sheetId: number) {
      const studentId = this.properties.studentId;
      if (!studentId || !this.properties.visible) {
        return;
      }
      getComponentAsyncController(this).poll({
        getContextKey: () => this.contextKey(),
        tick: () => ApiClient.fetchStaffPracticeSheet(studentId, sheetId),
        shouldContinue: ({ practice_sheet }) =>
          practice_sheet.status === "queued" || practice_sheet.status === "generating",
        onTick: ({ practice_sheet }) => {
          this.syncSheetState(practice_sheet);
        },
        onComplete: () => {
          this.triggerEvent("updated");
        },
        onTimeout: () => {
          this.setData({
            noticeMessage: "巩固练习卷仍在后台排版中，请稍后点击“刷新状态”查看最新进度。"
          });
        }
      });
    },

    async loadSheetDetail(sheetId: number) {
      const studentId = this.properties.studentId;
      if (!studentId || !sheetId) {
        return;
      }
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ loading: true, errorMessage: "" }),
        task: () => ApiClient.fetchStaffPracticeSheet(studentId, sheetId),
        onSuccess: ({ practice_sheet }) => {
          this.syncSheetState(practice_sheet, { resetSelection: true });
          if (practice_sheet.status === "queued" || practice_sheet.status === "generating") {
            this.schedulePoll(practice_sheet.id);
          } else {
            this.triggerEvent("updated");
          }
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "加载巩固练习卷详情失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ loading: false })
      });
    },

    onPickQuestionCount(event: WechatMiniprogram.BaseEvent) {
      const count = Number(event.currentTarget.dataset.count || 6);
      this.setData({ questionCount: count, errorMessage: "" });
    },

    async runSheetAction(
      action: () => Promise<{ practice_sheet: PracticeSheetItem }>,
      messages: { ready: string; pending: string; fallbackError: string }
    ) {
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
        task: action,
        onSuccess: ({ practice_sheet }) => {
          this.syncSheetState(practice_sheet, { resetSelection: true });
          this.setData({
            noticeMessage: practice_sheet.status === "ready" ? messages.ready : messages.pending
          });
          this.triggerEvent("updated");
          if (practice_sheet.status === "queued" || practice_sheet.status === "generating") {
            this.schedulePoll(practice_sheet.id);
          }
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, messages.fallbackError)
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    async onGenerateSheet() {
      const studentId = this.properties.studentId;
      const mistakeIds = (this.properties.selectedMistakeIds || [])
        .map((id: unknown) => Number(id))
        .filter((id: number) => id > 0);
      if (!studentId || this.data.busy) {
        return;
      }
      if (mistakeIds.length < 1 || mistakeIds.length > 10) {
        this.setData({ errorMessage: "请先在错题本勾选 1 至 10 条薄弱错题记录后再生成巩固练习卷" });
        return;
      }

      await this.runSheetAction(
        () =>
          ApiClient.createStaffPracticeSheet(studentId, {
            mistake_ids: mistakeIds,
            question_count: this.data.questionCount,
            practice_date: getTodayIsoDate()
          }),
        {
          ready: "AI 变式题与 A4 巩固练习卷已生成，可直接打开微信打印。",
          pending: "已提交后台生成变式题与 A4 PDF，正在自动刷新进度...",
          fallbackError: "生成巩固练习卷失败，请稍后重试"
        }
      );
    },

    async onRetrySheet() {
      const studentId = this.properties.studentId;
      const sheetId = this.data.sheet?.id;
      if (!studentId || !sheetId || this.data.busy) {
        return;
      }

      await this.runSheetAction(
        () => ApiClient.retryStaffPracticeSheet(studentId, sheetId),
        {
          ready: "重试成功，A4 巩固练习卷已重新排版就绪。",
          pending: "已重新发起生成，正在自动刷新状态...",
          fallbackError: "重试生成失败，请稍后重试"
        }
      );
    },

    onManualRefresh() {
      const sheetId = this.data.sheet?.id;
      if (sheetId) {
        this.loadSheetDetail(sheetId);
      }
    },

    // Reverse-tick handler: default is all passed; tapping flags/unflags a still-wrong mistake.
    onToggleFailedMistake(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const sheet = this.data.sheet;
      if (!id || !sheet || this.data.settling || this.data.isSettled) {
        return;
      }
      const targetRow = this.data.settlementRows.find((row) => row.id === id);
      if (!targetRow || targetRow.isMastered) {
        return;
      }

      const nextMap: Record<number, boolean> = { ...this.data.failedIdsMap };
      if (nextMap[id]) {
        delete nextMap[id];
      } else {
        nextMap[id] = true;
      }

      // Reset pending idempotency key whenever the tutor modifies the reverse-tick selection.
      this.setData({ pendingIdempotencyKey: "", errorMessage: "" });
      this.syncSheetState(sheet, { failedIdsMap: nextMap });
    },

    async onOpenPdfForPrint() {
      const studentId = this.properties.studentId;
      const sheet = this.data.sheet;
      if (!studentId || !sheet || this.data.downloadingPdf) {
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ downloadingPdf: true, errorMessage: "", noticeMessage: "" }),
        task: async () => {
          // Refresh detail before download to ensure a fresh 15-minute private signed PDF URL.
          const { practice_sheet } = await ApiClient.fetchStaffPracticeSheet(studentId, sheet.id);
          const signedUrl = practice_sheet.pdf_file?.signed_url;
          if (!signedUrl) {
            return { practice_sheet, opened: false };
          }

          const tempFilePath = await new Promise<string>((resolve, reject) => {
            wx.downloadFile({
              url: signedUrl,
              success: (res) => {
                if (res.statusCode >= 200 && res.statusCode < 300 && res.tempFilePath) {
                  resolve(res.tempFilePath);
                } else {
                  reject(new Error(`下载 PDF 失败（状态码 ${res.statusCode}）`));
                }
              },
              fail: (err) => reject(new Error(err.errMsg || "下载 PDF 文件失败"))
            });
          });

          await new Promise<void>((resolve, reject) => {
            wx.openDocument({
              filePath: tempFilePath,
              fileType: "pdf",
              showMenu: true,
              success: () => resolve(),
              fail: (err) => reject(new Error(err.errMsg || "微信文档预览打开失败"))
            });
          });

          return { practice_sheet, opened: true };
        },
        onSuccess: ({ practice_sheet, opened }) => {
          this.syncSheetState(practice_sheet);
          if (!opened) {
            this.setData({
              errorMessage: "当前巩固练习卷尚未生成可下载的 A4 PDF 文件"
            });
            return;
          }
          this.setData({
            noticeMessage: "已在微信文档中打开 A4 PDF，可点击右上角菜单直接隔空打印或转发打印。"
          });
        },
        onError: (error) => {
          this.setData({
            errorMessage: error instanceof Error ? error.message : "打开 A4 PDF 失败，请稍后重试"
          });
        },
        onFinally: () => this.setData({ downloadingPdf: false })
      });
    },

    // One-tap reverse-tick batch settlement with retry-safe client idempotency_key.
    async onSettleReviews() {
      const studentId = this.properties.studentId;
      const sheet = this.data.sheet;
      if (
        !studentId ||
        !sheet ||
        this.data.settling ||
        this.data.isSettled ||
        sheet.all_source_mistakes_mastered
      ) {
        return;
      }

      const failedMistakeIds = Object.keys(this.data.failedIdsMap)
        .filter((key) => Boolean(this.data.failedIdsMap[Number(key)]))
        .map((key) => Number(key));
      const idempotencyKey =
        this.data.pendingIdempotencyKey || generateReviewIdempotencyKey(sheet.id);

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () =>
          this.setData({
            settling: true,
            pendingIdempotencyKey: idempotencyKey,
            errorMessage: "",
            noticeMessage: ""
          }),
        task: () =>
          ApiClient.settlePracticeSheetReviews(studentId, sheet.id, {
            failed_mistake_ids: failedMistakeIds,
            idempotency_key: idempotencyKey,
            review_date: getTodayIsoDate()
          }),
        onSuccess: (res) => {
          const notice = formatReviewSettlementNotice(res.summary, res.idempotent_replay);
          this.syncSheetState(res.practice_sheet, { resetSelection: true });
          this.setData({ noticeMessage: notice });
          this.triggerEvent("settled", {
            summary: res.summary,
            idempotentReplay: res.idempotent_replay
          });
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "提交复测结算失败，可点击重试（不会重复推进档位）")
          });
        },
        onFinally: () => this.setData({ settling: false })
      });
    },

    onToggleGuideCardsPreview() {
      this.setData({ guideCardsExpanded: !this.data.guideCardsExpanded });
    },

    onOpenGuideCardModal(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const sheet = this.data.sheet;
      const source = this.data.bundledGuideRows.find((item) => item.id === mistakeId);
      if (!mistakeId || !sheet || !source) {
        return;
      }

      const targetMistake: MistakeRecordItem = {
        id: source.id,
        student_id: this.properties.studentId,
        campus_id: sheet.campus_id,
        daily_report_id: null,
        daily_report_photo_id: null,
        mistake_extraction_id: null,
        recorded_date: sheet.practice_date,
        grade: this.properties.studentGrade,
        subject: source.subject,
        question_summary: source.question_summary,
        knowledge_tags: source.knowledge_tags,
        cause_diagnosis: "",
        status: source.status,
        status_label: source.status_label,
        next_status: source.status,
        next_status_label: source.next_pass_stage_label || "",
        status_updated_at: null,
        status_updated_time_label: null,
        status_updated_by_name: null,
        updated_by_name: null,
        source: "manual",
        source_label: "巩固练习卷关联错题",
        source_media_asset_id: null,
        source_photo: null,
        created_at: null,
        updated_at: null,
        guide_card: source.guide_card || null
      };

      this.setData({
        guideCardModalVisible: true,
        guideCardMistake: targetMistake
      });
    },

    onCloseGuideCardModal() {
      this.setData({
        guideCardModalVisible: false,
        guideCardMistake: null
      });
    },

    onGuideCardUpdated() {
      const sheetId = this.data.sheet?.id;
      if (sheetId) {
        this.loadSheetDetail(sheetId);
      }
    },

    async onConfirmPublishSheet() {
      const studentId = this.properties.studentId;
      const sheet = this.data.sheet;
      if (!studentId || !sheet || this.data.publishingSheet || this.data.settling || sheet.status !== "ready") {
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () =>
          this.setData({
            publishingSheet: true,
            errorMessage: "",
            noticeMessage: ""
          }),
        task: () => ApiClient.confirmPublishPracticeSheet(studentId, sheet.id),
        onSuccess: (res) => {
          this.syncSheetState(res.practice_sheet);
          const releasedCount = res.published_guide_card_count || 0;
          this.setData({
            noticeMessage:
              releasedCount > 0
                ? `已确认下发巩固练习卷，并同步放行 ${releasedCount} 张防剧透启发式讲题卡（家长端参考答案默认折叠）。`
                : "已确认下发本份巩固练习卷并记录核验状态。"
          });
          this.triggerEvent("updated");
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "确认下发巩固练习卷失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ publishingSheet: false })
      });
    },

    onClose() {
      getComponentAsyncController(this).dispose();
      this.triggerEvent("close");
    }
  }
});
