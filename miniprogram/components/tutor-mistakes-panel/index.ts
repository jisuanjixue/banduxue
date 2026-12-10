import { ApiClient } from "../../services/api";
import {
  MistakeExtractionItem,
  MistakeRecordItem,
  MistakeStatus,
  MistakeSubject,
  MistakeSummary
} from "../../types/mistake";
import { StudentItem } from "../../types/student";
import { getTodayIsoDate } from "../../utils/date";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";

const SUBJECT_FILTER_OPTIONS = [
  { key: "", label: "全部" },
  { key: "数学", label: "数学" },
  { key: "语文", label: "语文" },
  { key: "英语", label: "英语" }
];

const SUBJECT_EDIT_OPTIONS: MistakeSubject[] = ["数学", "语文", "英语"];

const STATUS_OPTIONS = [
  { key: "", label: "全部状态" },
  { key: "pending_correction", label: "待订正" },
  { key: "corrected_on_site", label: "当场已订正" },
  { key: "mastered", label: "巩固已通关" }
];

const STATUS_EDIT_OPTIONS: Array<{ key: MistakeStatus; label: string }> = [
  { key: "pending_correction", label: "待订正" },
  { key: "corrected_on_site", label: "当场已订正" },
  { key: "mastered", label: "巩固已通关" }
];

interface MistakeCardView extends MistakeRecordItem {
  selected: boolean;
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
    subjectFilterOptions: SUBJECT_FILTER_OPTIONS,
    subjectEditOptions: SUBJECT_EDIT_OPTIONS,
    statusOptions: STATUS_OPTIONS,
    statusEditOptions: STATUS_EDIT_OPTIONS,
    selectedSubject: "",
    selectedStatus: "",
    summary: {
      total_count: 0,
      pending_count: 0,
      corrected_count: 0,
      mastered_count: 0
    } as MistakeSummary,
    activeExtractions: [] as MistakeExtractionItem[],
    mistakes: [] as MistakeCardView[],
    selectedIdsMap: {} as Record<number, boolean>,
    selectedCount: 0,
    noticeMessage: "",
    errorMessage: "",
    editorVisible: false,
    editorMode: "create" as "create" | "edit",
    editingMistakeId: 0,
    editingExtractionId: 0,
    editingPhotoUrl: "",
    formSubject: "数学" as MistakeSubject,
    formSummary: "",
    formTagsText: "",
    formCause: "",
    formStatus: "pending_correction" as MistakeStatus,
    formError: ""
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

    async bootstrapStudents() {
      const guard = getComponentRequestGuard(this);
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
          this.setData({ mistakes: [], activeExtractions: [], selectedIdsMap: {}, selectedCount: 0 });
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
      this.clearPollTimer();
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      if (!options.silent) {
        this.setData({ loadingMistakes: true, errorMessage: "" });
      }

      try {
        const payload = await ApiClient.fetchStaffStudentMistakes(targetId, {
          subject: this.data.selectedSubject || undefined,
          status: this.data.selectedStatus || undefined
        });
        if (!guard.isCurrent(token) || this.data.selectedStudentId !== targetId) {
          return;
        }
        const selectedMap = this.data.selectedIdsMap;
        const views: MistakeCardView[] = (payload.mistakes || []).map((item) => ({
          ...item,
          selected: Boolean(selectedMap[item.id])
        }));
        const nextSelectedCount = views.filter((m) => m.selected).length;

        this.setData({
          summary: payload.summary,
          activeExtractions: payload.active_extractions || [],
          mistakes: views,
          selectedCount: nextSelectedCount
        });

        const hasInFlight = (payload.active_extractions || []).some(
          (ext) => ext.status === "queued" || ext.status === "processing"
        );
        if (hasInFlight) {
          this.schedulePoll(targetId);
        }
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载学员错题本失败，请稍后重试")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loadingMistakes: false });
        }
      }
    },

    schedulePoll(studentId: number) {
      this.clearPollTimer();
      const self = this as unknown as { _pollTimer?: number };
      self._pollTimer = setTimeout(() => {
        if (this.data.selectedStudentId === studentId) {
          this.loadStudentMistakes(studentId, { silent: true });
        }
      }, 1500) as unknown as number;
    },

    onSelectStudent(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      if (!id || id === this.data.selectedStudentId) {
        return;
      }
      const chosen = this.data.students.find((s) => s.id === id) || null;
      this.setData({
        selectedStudentId: id,
        selectedStudent: chosen,
        selectedIdsMap: {},
        selectedCount: 0,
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
      const nextMap: Record<number, boolean> = { ...this.data.selectedIdsMap };
      nextMap[id] = !nextMap[id];
      const nextMistakes = this.data.mistakes.map((item) =>
        item.id === id ? { ...item, selected: nextMap[id] } : item
      );
      const selectedCount = nextMistakes.filter((item) => item.selected).length;
      this.setData({
        selectedIdsMap: nextMap,
        mistakes: nextMistakes,
        selectedCount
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
          if (!tempFilePath) {
            return;
          }
          this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
          try {
            const result = await ApiClient.uploadMistakeExtractionPhoto(studentId, {
              filePath: tempFilePath,
              recorded_date: getTodayIsoDate()
            });
            const ext = result.extraction;
            if (ext.status === "succeeded") {
              this.setData({
                noticeMessage: `AI 已从照片自动切分并入库 ${ext.extracted_count} 道错题记录。`
              });
            } else if (ext.status === "queued" || ext.status === "processing") {
              this.setData({ noticeMessage: "错题照片已加密上传，后台 AI 正在切分识题..." });
            } else {
              this.setData({
                noticeMessage: ext.error_message || "未识别出有效错题，可一键重试或手动补录。"
              });
            }
            await this.loadStudentMistakes(studentId, { silent: true });
          } catch (error) {
            this.setData({
              errorMessage: formatApiError(error, "上传错题照片失败，请重试")
            });
          } finally {
            this.setData({ busy: false });
          }
        }
      });
    },

    async onRetryExtraction(event: WechatMiniprogram.BaseEvent) {
      const extractionId = Number(event.currentTarget.dataset.id || 0);
      const studentId = this.data.selectedStudentId;
      if (!extractionId || !studentId || this.data.busy) {
        return;
      }

      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const result = await ApiClient.retryMistakeExtraction(studentId, extractionId);
        const ext = result.extraction;
        this.setData({
          noticeMessage:
            ext.status === "succeeded"
              ? `重试识别成功，已自动切分并入库 ${ext.extracted_count} 道错题记录。`
              : ext.error_message || "已重新提交 AI 视觉识题，请稍候查看结果。"
        });
        await this.loadStudentMistakes(studentId, { silent: true });
      } catch (error) {
        this.setData({
          errorMessage: formatApiError(error, "重试识别失败，请改为手动补录")
        });
      } finally {
        this.setData({ busy: false });
      }
    },

    async onAdvanceStatus(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const nextStatus = String(event.currentTarget.dataset.nextStatus || "") as MistakeStatus;
      const studentId = this.data.selectedStudentId;
      if (!mistakeId || !nextStatus || !studentId || this.data.busy) {
        return;
      }

      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const { mistake } = await ApiClient.updateStaffMistakeStatus(studentId, mistakeId, nextStatus);
        this.setData({
          noticeMessage: `已将该错题状态更新为“${mistake.status_label}”。`
        });
        await this.loadStudentMistakes(studentId, { silent: true });
      } catch (error) {
        this.setData({
          errorMessage: formatApiError(error, "更新错题状态失败，请重试")
        });
      } finally {
        this.setData({ busy: false });
      }
    },

    onOpenManualCreate(event: WechatMiniprogram.BaseEvent) {
      const extractionId = Number(event.currentTarget.dataset.extractionId || 0);
      const photoUrl = String(event.currentTarget.dataset.photoUrl || "");
      const grade = this.data.selectedStudent?.grade || 3;
      this.setData({
        editorVisible: true,
        editorMode: "create",
        editingMistakeId: 0,
        editingExtractionId: extractionId,
        editingPhotoUrl: photoUrl,
        formSubject: "数学",
        formSummary: "",
        formTagsText: `${grade}年级数学`,
        formCause: "",
        formStatus: "pending_correction",
        formError: ""
      });
    },

    onOpenEditMistake(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.mistakes.find((m) => m.id === mistakeId);
      if (!item) {
        return;
      }
      this.setData({
        editorVisible: true,
        editorMode: "edit",
        editingMistakeId: item.id,
        editingExtractionId: 0,
        editingPhotoUrl: item.source_photo?.signed_url || "",
        formSubject: item.subject,
        formSummary: item.question_summary,
        formTagsText: (item.knowledge_tags || []).join("，"),
        formCause: item.cause_diagnosis,
        formStatus: item.status,
        formError: ""
      });
    },

    onCloseEditor() {
      this.setData({ editorVisible: false, formError: "" });
    },

    onStopPropagation() {
      // Keep taps inside modal from dismissing backdrop
    },

    onPickFormSubject(event: WechatMiniprogram.BaseEvent) {
      const sub = String(event.currentTarget.dataset.subject || "数学") as MistakeSubject;
      this.setData({ formSubject: sub, formError: "" });
    },

    onPickFormStatus(event: WechatMiniprogram.BaseEvent) {
      const st = String(event.currentTarget.dataset.status || "pending_correction") as MistakeStatus;
      this.setData({ formStatus: st, formError: "" });
    },

    onFormInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const field = String(event.currentTarget.dataset.field || "");
      if (!field) {
        return;
      }
      this.setData({ [field]: event.detail?.value || "", formError: "" });
    },

    async onSubmitEditor() {
      const studentId = this.data.selectedStudentId;
      if (!studentId || this.data.busy) {
        return;
      }

      const summary = this.data.formSummary.trim();
      const cause = this.data.formCause.trim();
      const tags = this.data.formTagsText
        .split(/[,，、;\n]+/)
        .map((t) => t.trim())
        .filter((t) => t.length > 0);

      if (!summary) {
        this.setData({ formError: "请填写错题题干摘要" });
        return;
      }
      if (!cause) {
        this.setData({ formError: "请填写错因诊断说明" });
        return;
      }
      if (tags.length === 0) {
        this.setData({ formError: "请至少填写 1 个小学知识点标签（多个标签用逗号分隔）" });
        return;
      }

      this.setData({ busy: true, formError: "", errorMessage: "", noticeMessage: "" });
      try {
        if (this.data.editorMode === "create") {
          await ApiClient.createManualMistake(studentId, {
            subject: this.data.formSubject,
            question_summary: summary,
            knowledge_tags: tags,
            cause_diagnosis: cause,
            recorded_date: getTodayIsoDate(),
            mistake_extraction_id: this.data.editingExtractionId || undefined
          });
          this.setData({
            editorVisible: false,
            noticeMessage: "已手动补录错题记录并归入该学员个人错题本。"
          });
        } else {
          await ApiClient.updateStaffMistake(studentId, this.data.editingMistakeId, {
            subject: this.data.formSubject,
            question_summary: summary,
            knowledge_tags: tags,
            cause_diagnosis: cause,
            status: this.data.formStatus
          });
          this.setData({
            editorVisible: false,
            noticeMessage: "已保存错题记录修正内容与最新掌握状态。"
          });
        }
        await this.loadStudentMistakes(studentId, { silent: true });
      } catch (error) {
        this.setData({
          formError: formatApiError(error, "保存错题记录失败，请检查内容后重试")
        });
      } finally {
        this.setData({ busy: false });
      }
    },

    onPreviewPhoto(event: WechatMiniprogram.BaseEvent) {
      const url = String(event.currentTarget.dataset.url || "");
      if (!url) {
        return;
      }
      wx.previewImage({ current: url, urls: [url] });
    },

    onPracticeSheetHint() {
      if (this.data.selectedCount === 0) {
        this.setData({ noticeMessage: "请先勾选左侧 1 条及以上错题记录，后续可直接导出 A4 巩固练习卷。" });
      } else {
        this.setData({
          noticeMessage: `已勾选 ${this.data.selectedCount} 道错题，A4 PDF 巩固练习卷导出功能将在任务单 12 接入。`
        });
      }
    }
  }
});
