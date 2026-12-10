import { ApiClient } from "../../services/api";
import { PracticeSheetItem } from "../../types/practice-sheet";
import { getTodayIsoDate } from "../../utils/date";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

const QUESTION_COUNT_OPTIONS = [5, 6, 7, 8, 9, 10];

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
    mastering: false,
    sheet: null as PracticeSheetItem | null,
    noticeMessage: "",
    errorMessage: ""
  },

  observers: {
    "visible, initialSheetId"(visible: boolean, initialSheetId: number) {
      const self = this as unknown as { _openedKey?: string };
      if (!visible) {
        self._openedKey = "";
        getComponentAsyncController(this).dispose();
        this.setData({ loading: false, busy: false, downloadingPdf: false, mastering: false });
        return;
      }
      const nextKey = `${this.properties.studentId}:${initialSheetId}:${(this.properties.selectedMistakeIds || []).join(",")}`;
      if (self._openedKey === nextKey) {
        return;
      }
      self._openedKey = nextKey;
      this.setData({ noticeMessage: "", errorMessage: "", questionCount: 6 });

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
          this.setData({ sheet: practice_sheet });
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
          this.setData({ sheet: practice_sheet });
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
          this.setData({
            sheet: practice_sheet,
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
          if (!opened) {
            this.setData({
              sheet: practice_sheet,
              errorMessage: "当前巩固练习卷尚未生成可下载的 A4 PDF 文件"
            });
            return;
          }
          this.setData({
            sheet: practice_sheet,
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

    async onBatchMaster() {
      const studentId = this.properties.studentId;
      const sheet = this.data.sheet;
      if (!studentId || !sheet || this.data.mastering || sheet.all_source_mistakes_mastered) {
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ mastering: true, errorMessage: "", noticeMessage: "" }),
        task: () => ApiClient.batchMasterPracticeSheet(studentId, sheet.id),
        onSuccess: (res) => {
          this.setData({
            sheet: res.practice_sheet,
            noticeMessage: `已将本卷关联的 ${res.mastered_count} 道错题记录批量更新为“巩固已通关”。`
          });
          this.triggerEvent("mastered", { masteredCount: res.mastered_count });
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "批量标记已通关失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ mastering: false })
      });
    },

    onClose() {
      getComponentAsyncController(this).dispose();
      this.triggerEvent("close");
    },

    onStopPropagation() {
      // Prevent modal card taps from closing the backdrop
    }
  }
});
