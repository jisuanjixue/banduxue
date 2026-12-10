import { ApiClient } from "../../services/api";
import {
  MistakeExtractionItem,
  MistakeRecordItem,
  MistakeStatus,
  MistakeSubject,
  MistakeSummary,
  StaffMistakesPayload
} from "../../types/mistake";
import { PracticeSheetItem } from "../../types/practice-sheet";
import { StudentItem } from "../../types/student";
import { getTodayIsoDate } from "../../utils/date";
import {
  MISTAKE_STATUS_EDIT_OPTIONS,
  MISTAKE_STATUS_FILTER_OPTIONS,
  MISTAKE_SUBJECT_EDIT_OPTIONS,
  MISTAKE_SUBJECT_FILTER_OPTIONS,
  previewSinglePhoto
} from "../../utils/mistakes";
import {
  formatApiError,
  getComponentAsyncController,
  getComponentRequestGuard
} from "../../utils/request-guard";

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
    subjectFilterOptions: MISTAKE_SUBJECT_FILTER_OPTIONS,
    subjectEditOptions: MISTAKE_SUBJECT_EDIT_OPTIONS,
    statusOptions: MISTAKE_STATUS_FILTER_OPTIONS,
    statusEditOptions: MISTAKE_STATUS_EDIT_OPTIONS,
    selectedSubject: "",
    selectedStatus: "",
    summary: {
      total_count: 0,
      pending_count: 0,
      corrected_count: 0,
      mastered_count: 0
    } as MistakeSummary,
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
    editingMistakeId: 0,
    editingExtractionId: 0,
    editingPhotoUrl: "",
    formSubject: "数学" as MistakeSubject,
    formSummary: "",
    formTagsText: "",
    formCause: "",
    formStatus: "pending_correction" as MistakeStatus,
    summaryError: "",
    tagsError: "",
    causeError: "",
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
      const selectedMap: Record<number, boolean> = { ...this.data.selectedIdsMap };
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
      const selectedMistakeIds = Object.keys(selectedMap)
        .filter((key) => Boolean(selectedMap[Number(key)]))
        .map((key) => Number(key));

      const patch: Record<string, unknown> = {
        summary: payload.summary,
        activeExtractions: payload.active_extractions || [],
        mistakes: views,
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
        selectedIdsMap: {},
        selectedMistakeIds: [],
        selectedCount: 0,
        practiceSheets: [],
        practiceModalVisible: false,
        practiceModalSheetId: 0,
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
      const selectedMistakeIds = Object.keys(nextMap)
        .filter((key) => Boolean(nextMap[Number(key)]))
        .map((key) => Number(key));
      this.setData({
        selectedIdsMap: nextMap,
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
        summaryError: "",
        tagsError: "",
        causeError: "",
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
        summaryError: "",
        tagsError: "",
        causeError: "",
        formError: ""
      });
    },

    onCloseEditor() {
      this.setData({
        editorVisible: false,
        summaryError: "",
        tagsError: "",
        causeError: "",
        formError: ""
      });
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
      const clearPatch: Record<string, unknown> = { [field]: event.detail?.value || "", formError: "" };
      if (field === "formSummary") clearPatch.summaryError = "";
      if (field === "formTagsText") clearPatch.tagsError = "";
      if (field === "formCause") clearPatch.causeError = "";
      this.setData(clearPatch);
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

      const summaryError = summary ? "" : "请填写错题题干摘要";
      const tagsError = tags.length > 0 ? "" : "请至少填写 1 个小学知识点标签（多个标签用逗号分隔）";
      const causeError = cause ? "" : "请填写错因诊断说明";
      if (summaryError || tagsError || causeError) {
        this.setData({ summaryError, tagsError, causeError, formError: "" });
        return;
      }

      const mode = this.data.editorMode;
      const editingMistakeId = this.data.editingMistakeId;
      const editingExtractionId = this.data.editingExtractionId;
      const formSubject = this.data.formSubject;
      const formStatus = this.data.formStatus;

      await getComponentAsyncController(this).run({
        getContextKey: () => this.studentContextKey(),
        onStart: () =>
          this.setData({
            busy: true,
            summaryError: "",
            tagsError: "",
            causeError: "",
            formError: "",
            errorMessage: "",
            noticeMessage: ""
          }),
        task: async () => {
          if (mode === "create") {
            await ApiClient.createManualMistake(studentId, {
              subject: formSubject,
              question_summary: summary,
              knowledge_tags: tags,
              cause_diagnosis: cause,
              // Preserve the original photo's recorded_date when falling back from a prior-day extraction.
              recorded_date: editingExtractionId ? undefined : getTodayIsoDate(),
              mistake_extraction_id: editingExtractionId || undefined
            });
          } else {
            await ApiClient.updateStaffMistake(studentId, editingMistakeId, {
              subject: formSubject,
              question_summary: summary,
              knowledge_tags: tags,
              cause_diagnosis: cause,
              status: formStatus
            });
          }
          return ApiClient.fetchStaffStudentMistakes(studentId, {
            subject: this.data.selectedSubject || undefined,
            status: this.data.selectedStatus || undefined
          });
        },
        onSuccess: (fresh) => {
          this.applyMistakesPayload(fresh);
          this.setData({
            editorVisible: false,
            noticeMessage:
              mode === "create"
                ? "已手动补录错题记录并归入该学员个人错题本。"
                : "已保存错题记录修正内容与最新掌握状态。"
          });
        },
        onError: (error) => {
          this.setData({
            formError: formatApiError(error, "保存错题记录失败，请检查内容后重试")
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    onPreviewPhoto(event: WechatMiniprogram.BaseEvent) {
      previewSinglePhoto(String(event.currentTarget.dataset.url || ""));
    },

    onOpenPracticeSheetExport() {
      const selectedIds = this.data.selectedMistakeIds;
      if (selectedIds.length === 0) {
        this.setData({
          errorMessage: "请先勾选左侧 1 至 10 条错题记录，再导出 A4 巩固练习卷。",
          noticeMessage: ""
        });
        return;
      }
      if (selectedIds.length > 10) {
        this.setData({
          errorMessage: "单份巩固练习卷最多关联 10 条错题记录，请适当取消多余勾选。",
          noticeMessage: ""
        });
        return;
      }
      this.setData({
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
        selectedIdsMap: {},
        selectedMistakeIds: [],
        selectedCount: 0,
        noticeMessage:
          count > 0
            ? `已批量将 ${count} 道错题记录更新为“巩固已通关”。`
            : "已更新关联错题记录为“巩固已通关”。"
      });
      this.loadStudentMistakes(this.data.selectedStudentId, { silent: true });
    }
  }
});
