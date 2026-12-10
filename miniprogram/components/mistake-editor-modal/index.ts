import { ApiClient } from "../../services/api";
import { MistakeRecordItem, MistakeStatus, MistakeSubject } from "../../types/mistake";
import { getTodayIsoDate } from "../../utils/date";
import {
  MISTAKE_STATUS_EDIT_OPTIONS,
  MISTAKE_SUBJECT_EDIT_OPTIONS,
  previewSinglePhoto,
  validateMistakeForm
} from "../../utils/mistakes";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

Component({
  properties: {
    visible: {
      type: Boolean,
      value: false
    },
    mode: {
      type: String,
      value: "edit"
    },
    studentId: {
      type: Number,
      value: 0
    },
    studentGrade: {
      type: Number,
      value: 3
    },
    mistake: {
      type: Object,
      value: undefined
    },
    extractionId: {
      type: Number,
      value: 0
    },
    photoUrl: {
      type: String,
      value: ""
    }
  },

  data: {
    busy: false,
    subjectEditOptions: MISTAKE_SUBJECT_EDIT_OPTIONS,
    statusEditOptions: MISTAKE_STATUS_EDIT_OPTIONS,
    formSubject: "数学" as MistakeSubject,
    formSummary: "",
    formTagsText: "",
    formCause: "",
    formStatus: "pending_correction" as MistakeStatus,
    resolvedPhotoUrl: "",
    summaryError: "",
    tagsError: "",
    causeError: "",
    formError: ""
  },

  observers: {
    "visible, mode, mistake, extractionId, photoUrl"(visible: boolean) {
      if (!visible) {
        getComponentAsyncController(this).dispose();
        this.setData({ busy: false, summaryError: "", tagsError: "", causeError: "", formError: "" });
        return;
      }
      this.hydrateForm();
    }
  },

  lifetimes: {
    detached() {
      getComponentAsyncController(this).dispose();
    }
  },

  methods: {
    currentMistake(): MistakeRecordItem | null {
      const raw = this.properties.mistake as unknown as MistakeRecordItem | null | undefined;
      return raw && typeof raw.id === "number" ? raw : null;
    },

    contextKey(): string {
      if (!this.properties.visible || this.properties.studentId <= 0) {
        return "";
      }
      const mistakeId = this.currentMistake()?.id || 0;
      return `${this.properties.studentId}:${this.properties.mode}:${mistakeId}:${this.properties.extractionId}`;
    },

    hydrateForm() {
      const mode = this.properties.mode === "create" ? "create" : "edit";
      const item = this.currentMistake();
      if (mode === "edit" && item) {
        this.setData({
          formSubject: item.subject || "数学",
          formSummary: item.question_summary || "",
          formTagsText: (item.knowledge_tags || []).join("，"),
          formCause: item.cause_diagnosis || "",
          formStatus: item.status || "pending_correction",
          resolvedPhotoUrl: item.source_photo?.signed_url || this.properties.photoUrl || "",
          summaryError: "",
          tagsError: "",
          causeError: "",
          formError: ""
        });
      } else {
        const grade = this.properties.studentGrade || 3;
        this.setData({
          formSubject: "数学",
          formSummary: "",
          formTagsText: `${grade}年级数学`,
          formCause: "",
          formStatus: "pending_correction",
          resolvedPhotoUrl: this.properties.photoUrl || "",
          summaryError: "",
          tagsError: "",
          causeError: "",
          formError: ""
        });
      }
    },

    onPickSubject(event: WechatMiniprogram.BaseEvent) {
      const sub = String(event.currentTarget.dataset.subject || "数学") as MistakeSubject;
      this.setData({ formSubject: sub, formError: "" });
    },

    onPickStatus(event: WechatMiniprogram.BaseEvent) {
      const st = String(event.currentTarget.dataset.status || "pending_correction") as MistakeStatus;
      this.setData({ formStatus: st, formError: "" });
    },

    onFormInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const field = String(event.currentTarget.dataset.field || "");
      if (!field) {
        return;
      }
      const patch: Record<string, unknown> = { [field]: event.detail?.value || "", formError: "" };
      if (field === "formSummary") patch.summaryError = "";
      if (field === "formTagsText") patch.tagsError = "";
      if (field === "formCause") patch.causeError = "";
      this.setData(patch);
    },

    onPreviewPhoto() {
      previewSinglePhoto(this.data.resolvedPhotoUrl);
    },

    async onSubmit() {
      const studentId = this.properties.studentId;
      if (!studentId || this.data.busy) {
        return;
      }

      const validation = validateMistakeForm({
        summary: this.data.formSummary,
        tagsText: this.data.formTagsText,
        cause: this.data.formCause
      });
      if (!validation.valid) {
        this.setData({
          summaryError: validation.summaryError,
          tagsError: validation.tagsError,
          causeError: validation.causeError,
          formError: ""
        });
        return;
      }

      const mode = this.properties.mode === "create" ? "create" : "edit";
      const editingItem = this.currentMistake();
      const extractionId = this.properties.extractionId;
      const formSubject = this.data.formSubject;
      const formStatus = this.data.formStatus;

      if (mode === "edit" && !editingItem?.id) {
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () =>
          this.setData({
            busy: true,
            summaryError: "",
            tagsError: "",
            causeError: "",
            formError: ""
          }),
        task: async () => {
          if (mode === "create") {
            return ApiClient.createManualMistake(studentId, {
              subject: formSubject,
              question_summary: validation.summary,
              knowledge_tags: validation.tags,
              cause_diagnosis: validation.cause,
              // Preserve original photo's recorded_date when falling back from a prior-day extraction.
              recorded_date: extractionId ? undefined : getTodayIsoDate(),
              mistake_extraction_id: extractionId || undefined
            });
          }
          return ApiClient.updateStaffMistake(studentId, editingItem!.id, {
            subject: formSubject,
            question_summary: validation.summary,
            knowledge_tags: validation.tags,
            cause_diagnosis: validation.cause,
            status: formStatus
          });
        },
        onSuccess: ({ mistake }) => {
          this.triggerEvent("saved", { mode, mistake });
        },
        onError: (error) => {
          this.setData({
            formError: formatApiError(error, "保存错题记录失败，请检查内容后重试")
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    onClose() {
      getComponentAsyncController(this).dispose();
      this.triggerEvent("close");
    },

    onStopPropagation() {
      // Prevent taps inside modal card from closing backdrop
    }
  }
});
