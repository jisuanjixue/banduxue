// Thin WeChat Mini Program component shell for the Tutor School Class Homework panel.
// All class/date concurrency guards, AI notice-photo parsing & safety-rejection rules,
// and append-mode draft persistence live in modules/school-homework-flow.ts.

import { mountWechatSchoolHomeworkFlow } from "../../adapters/school-homework-wechat";
import {
  HomeworkPanelSection,
  HomeworkRowView,
  SchoolHomeworkFlow
} from "../../modules/school-homework-flow";
import {
  HomeworkDraftItem,
  HomeworkSchoolClassSummary,
  SyncedStudentBrief
} from "../../types/homework";
import { formatIsoDate } from "../../utils/date";
import { CUSTOM_ESTIMATE_PRESETS, DEFAULT_SUBJECT_PRESETS } from "../../utils/homework";

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    activeSection: "class" as HomeworkPanelSection,
    homeworkDate: formatIsoDate(new Date()),
    schoolClasses: [] as HomeworkSchoolClassSummary[],
    schoolClassLabels: [] as string[],
    selectedClassIndex: 0,
    selectedClassLabel: "请选择日校班级",
    selectedClass: null as HomeworkSchoolClassSummary | null,
    syncedCount: 0,
    syncedStudents: [] as SyncedStudentBrief[],
    items: [] as HomeworkRowView[],
    subjectPresets: DEFAULT_SUBJECT_PRESETS,
    minutePresets: CUSTOM_ESTIMATE_PRESETS,
    loading: false,
    parsingPhoto: false,
    submitting: false,
    showManualForm: false,
    manualSubject: "数学",
    manualTitle: "",
    manualMinutes: 20,
    manualError: "",
    draftItems: [] as HomeworkDraftItem[],
    draftSourceMediaAssetId: null as number | null,
    draftError: "",
    aiFallbackMessage: "",
    noticeMessage: "",
    errorMessage: "",
    studentBoardSyncNonce: 0
  },

  lifetimes: {
    attached() {
      const host = this as unknown as { _flow?: SchoolHomeworkFlow };
      host._flow = mountWechatSchoolHomeworkFlow(this);
      void host._flow.bootstrap();
    },
    detached() {
      const host = this as unknown as { _flow?: SchoolHomeworkFlow };
      host._flow?.dispose();
      host._flow = undefined;
    }
  },

  observers: {
    refreshNonce(val: number) {
      void this.flow()?.handleRefreshNonce(val);
    }
  },

  methods: {
    flow(): SchoolHomeworkFlow | undefined {
      return (this as unknown as { _flow?: SchoolHomeworkFlow })._flow;
    },

    onSwitchSection(event: WechatMiniprogram.TouchEvent) {
      const section = String(event.currentTarget.dataset.section || "");
      if (section === "class" || section === "student") {
        this.flow()?.switchSection(section);
      }
    },

    onSchoolClassChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      void this.flow()?.selectSchoolClassByIndex(Number(event.detail?.value || 0));
    },

    onToggleManualForm() {
      this.flow()?.toggleManualForm();
    },

    onManualSubjectSelect(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.setManualSubject(String(event.currentTarget.dataset.subject || "数学"));
    },

    onManualTitleInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.flow()?.setManualTitle(event.detail?.value || "");
    },

    onManualMinutesSelect(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.setManualMinutes(Number(event.currentTarget.dataset.minutes || 20));
    },

    onSubmitManualItem() {
      void this.flow()?.submitManualItem();
    },

    onPickAndParsePhoto() {
      void this.flow()?.pickAndParsePhoto();
    },

    onDraftSubjectSelect(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.updateDraftSubject(
        Number(event.currentTarget.dataset.index),
        String(event.currentTarget.dataset.subject || "其他")
      );
    },

    onDraftTitleInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.flow()?.updateDraftTitle(
        Number(event.currentTarget.dataset.index),
        event.detail?.value || ""
      );
    },

    onDraftMinutesSelect(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.updateDraftMinutes(
        Number(event.currentTarget.dataset.index),
        Number(event.currentTarget.dataset.minutes || 20)
      );
    },

    onRemoveDraftItem(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.removeDraftItem(Number(event.currentTarget.dataset.index));
    },

    onAddEmptyDraftItem() {
      this.flow()?.addEmptyDraftItem();
    },

    onDiscardDraft() {
      this.flow()?.discardDraft();
    },

    onConfirmDraftSave() {
      void this.flow()?.confirmDraftSave();
    },

    onDeleteItem(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.deleteItem(
        Number(event.currentTarget.dataset.id || 0),
        String(event.currentTarget.dataset.title || "")
      );
    }
  }
});
