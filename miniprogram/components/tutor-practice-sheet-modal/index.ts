import { ApiClient } from "../../services/api";
import { PracticeSheetItem } from "../../types/practice-sheet";
import { getTodayIsoDate } from "../../utils/date";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";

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
        this.clearPollTimer();
        getComponentRequestGuard(this).invalidate();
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
        this.setData({ sheet: null });
      }
    }
  },

  lifetimes: {
    detached() {
      this.clearPollTimer();
      getComponentRequestGuard(this).invalidate();
    }
  },

  methods: {
    clearPollTimer() {
      const self = this as unknown as { _pollTimer?: number };
      if (self._pollTimer) {
        clearTimeout(self._pollTimer);
        self._pollTimer = undefined;
      }
    },

    schedulePoll(sheetId: number, attempt = 0) {
      this.clearPollTimer();
      if (!this.properties.visible || attempt >= 15) {
        return;
      }
      const studentId = this.properties.studentId;
      const self = this as unknown as { _pollTimer?: number };
      self._pollTimer = setTimeout(() => {
        if (this.properties.visible && this.properties.studentId === studentId) {
          this.loadSheetDetail(sheetId, { silent: true, attempt: attempt + 1 });
        }
      }, 1500) as unknown as number;
    },

    async loadSheetDetail(
      sheetId: number,
      options: { silent?: boolean; attempt?: number } = {}
    ) {
      const studentId = this.properties.studentId;
      if (!studentId || !sheetId) {
        return;
      }
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      if (!options.silent) {
        this.setData({ loading: true, errorMessage: "" });
      }

      try {
        const { practice_sheet } = await ApiClient.fetchStaffPracticeSheet(studentId, sheetId);
        if (!guard.isCurrent(token) || !this.properties.visible) {
          return;
        }
        this.setData({ sheet: practice_sheet });
        if (practice_sheet.status === "queued" || practice_sheet.status === "generating") {
          this.schedulePoll(practice_sheet.id, options.attempt || 0);
        } else {
          this.clearPollTimer();
          this.triggerEvent("updated");
        }
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载巩固练习卷详情失败，请稍后重试")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    onPickQuestionCount(event: WechatMiniprogram.BaseEvent) {
      const count = Number(event.currentTarget.dataset.count || 6);
      this.setData({ questionCount: count, errorMessage: "" });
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
        this.setData({ errorMessage: "请先在错题本勾选 1 至 10 条错题记录后再生成巩固练习卷" });
        return;
      }

      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const { practice_sheet } = await ApiClient.createStaffPracticeSheet(studentId, {
          mistake_ids: mistakeIds,
          question_count: this.data.questionCount,
          practice_date: getTodayIsoDate()
        });
        this.setData({
          sheet: practice_sheet,
          noticeMessage:
            practice_sheet.status === "ready"
              ? "AI 变式题与 A4 巩固练习卷已生成，可直接打开微信打印。"
              : "已提交后台生成变式题与 A4 PDF，正在自动刷新进度..."
        });
        this.triggerEvent("updated");
        if (practice_sheet.status === "queued" || practice_sheet.status === "generating") {
          this.schedulePoll(practice_sheet.id, 0);
        }
      } catch (error) {
        this.setData({
          errorMessage: formatApiError(error, "生成巩固练习卷失败，请稍后重试")
        });
      } finally {
        this.setData({ busy: false });
      }
    },

    async onRetrySheet() {
      const studentId = this.properties.studentId;
      const sheetId = this.data.sheet?.id;
      if (!studentId || !sheetId || this.data.busy) {
        return;
      }

      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const { practice_sheet } = await ApiClient.retryStaffPracticeSheet(studentId, sheetId);
        this.setData({
          sheet: practice_sheet,
          noticeMessage:
            practice_sheet.status === "ready"
              ? "重试成功，A4 巩固练习卷已重新排版就绪。"
              : "已重新发起生成，正在自动刷新状态..."
        });
        this.triggerEvent("updated");
        if (practice_sheet.status === "queued" || practice_sheet.status === "generating") {
          this.schedulePoll(practice_sheet.id, 0);
        }
      } catch (error) {
        this.setData({
          errorMessage: formatApiError(error, "重试生成失败，请稍后重试")
        });
      } finally {
        this.setData({ busy: false });
      }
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

      this.setData({ downloadingPdf: true, errorMessage: "", noticeMessage: "" });
      try {
        // Refresh detail before download to ensure a fresh 15-minute private signed PDF URL.
        const { practice_sheet } = await ApiClient.fetchStaffPracticeSheet(studentId, sheet.id);
        this.setData({ sheet: practice_sheet });
        const signedUrl = practice_sheet.pdf_file?.signed_url;
        if (!signedUrl) {
          this.setData({ errorMessage: "当前巩固练习卷尚未生成可下载的 A4 PDF 文件" });
          return;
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

        this.setData({
          noticeMessage: "已在微信文档中打开 A4 PDF，可点击右上角菜单直接隔空打印或转发打印。"
        });
      } catch (error) {
        this.setData({
          errorMessage: error instanceof Error ? error.message : "打开 A4 PDF 失败，请稍后重试"
        });
      } finally {
        this.setData({ downloadingPdf: false });
      }
    },

    async onBatchMaster() {
      const studentId = this.properties.studentId;
      const sheet = this.data.sheet;
      if (!studentId || !sheet || this.data.mastering || sheet.all_source_mistakes_mastered) {
        return;
      }

      this.setData({ mastering: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.batchMasterPracticeSheet(studentId, sheet.id);
        this.setData({
          sheet: res.practice_sheet,
          noticeMessage: `已将本卷关联的 ${res.mastered_count} 道错题记录批量更新为“巩固已通关”。`
        });
        this.triggerEvent("mastered", { masteredCount: res.mastered_count });
      } catch (error) {
        this.setData({
          errorMessage: formatApiError(error, "批量标记已通关失败，请稍后重试")
        });
      } finally {
        this.setData({ mastering: false });
      }
    },

    onClose() {
      this.clearPollTimer();
      this.triggerEvent("close");
    },

    onStopPropagation() {
      // Prevent modal card taps from closing the backdrop
    }
  }
});
