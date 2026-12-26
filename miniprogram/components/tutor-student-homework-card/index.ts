// Thin WeChat Mini Program component shell for the Tutor Student Homework Board card.
// All stale-student concurrency guards, deduplicated task actions, and live stopwatch
// lifecycle logic live in modules/student-homework-flow.ts.

import { mountWechatStudentHomeworkFlow } from "../../adapters/student-homework-wechat";
import {
  DEFAULT_QUICK_DURATIONS,
  DEFAULT_STUDENT_HOMEWORK_STATUS_OPTIONS,
  EMPTY_STUDENT_HOMEWORK_SUMMARY,
  StudentHomeworkFlow,
  StudentTaskRowView
} from "../../modules/student-homework-flow";
import { PinnedNextDayNote } from "../../types/daily-report";
import { StudentHomeworkStatus, StudentHomeworkSummary } from "../../types/homework";
import { StudentItem } from "../../types/student";
import { CUSTOM_ESTIMATE_PRESETS, DEFAULT_SUBJECT_PRESETS } from "../../utils/homework";

Component({
  properties: {
    homeworkDate: {
      type: String,
      value: ""
    },
    syncNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    students: [] as StudentItem[],
    studentLabels: [] as string[],
    selectedStudentIndex: 0,
    selectedStudentLabel: "请选择在托学员",
    selectedStudent: null as StudentItem | null,
    pinnedNextDayNote: null as PinnedNextDayNote | null,
    summary: EMPTY_STUDENT_HOMEWORK_SUMMARY as StudentHomeworkSummary,
    items: [] as StudentTaskRowView[],
    quickDurationPresets: DEFAULT_QUICK_DURATIONS,
    subjectPresets: DEFAULT_SUBJECT_PRESETS,
    statusOptions: DEFAULT_STUDENT_HOMEWORK_STATUS_OPTIONS,
    customMinutePresets: CUSTOM_ESTIMATE_PRESETS,
    expandedDurationKey: "",
    taskSheetVisible: false,
    activeSheetTaskKey: "",
    activeSheetTask: null as StudentTaskRowView | null,
    loading: false,
    mutating: false,
    showCustomForm: false,
    customSubject: "数学",
    customTitle: "",
    customEstimatedMinutes: 15,
    customError: "",
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    attached() {
      const host = this as unknown as { _flow?: StudentHomeworkFlow };
      host._flow = mountWechatStudentHomeworkFlow(this);
      void host._flow.bootstrap({
        homeworkDate: this.properties.homeworkDate,
        syncNonce: this.properties.syncNonce
      });
    },
    detached() {
      const host = this as unknown as { _flow?: StudentHomeworkFlow };
      host._flow?.dispose();
      host._flow = undefined;
    }
  },

  pageLifetimes: {
    hide() {
      this.flow()?.pauseStopwatch();
    },
    show() {
      this.flow()?.resumeStopwatch();
    }
  },

  observers: {
    "syncNonce, homeworkDate"(syncNonce: number, homeworkDate: string) {
      void this.flow()?.syncContext({ homeworkDate, syncNonce });
    }
  },

  methods: {
    flow(): StudentHomeworkFlow | undefined {
      return (this as unknown as { _flow?: StudentHomeworkFlow })._flow;
    },

    onStudentChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      void this.flow()?.selectStudentByIndex(Number(event.detail?.value || 0));
    },

    onCycleTaskStatus(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.cycleTaskStatus(String(event.currentTarget.dataset.key || ""));
    },

    onPickTaskStatus(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.pickTaskStatus(String(event.currentTarget.dataset.key || ""));
    },

    onQuickDurationTap(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.setTaskDuration(
        String(event.currentTarget.dataset.key || ""),
        Number(event.currentTarget.dataset.minutes || 0)
      );
    },

    onToggleMoreDurations(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.toggleMoreDurations(String(event.currentTarget.dataset.key || ""));
    },

    onToggleStopwatch(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.toggleStopwatch(String(event.currentTarget.dataset.key || ""));
    },

    onToggleExempt(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.toggleExempt(String(event.currentTarget.dataset.key || ""));
    },

    onDeleteCustomTask(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.deleteCustomTask(String(event.currentTarget.dataset.key || ""));
    },

    onOpenTaskSheet(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.openTaskSheet(String(event.currentTarget.dataset.key || ""));
    },

    onCloseTaskSheet() {
      this.flow()?.closeTaskSheet();
    },

    onSheetPickDuration(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.setTaskDuration(
        this.data.activeSheetTaskKey,
        Number(event.currentTarget.dataset.minutes || 0)
      );
    },

    onSheetPickStatus(event: WechatMiniprogram.BaseEvent) {
      const status = String(event.currentTarget.dataset.status || "") as StudentHomeworkStatus;
      void this.flow()?.setTaskStatus(this.data.activeSheetTaskKey, status);
    },

    onSheetToggleExempt() {
      void this.flow()?.toggleExempt(this.data.activeSheetTaskKey);
    },

    onSheetDeleteCustomTask() {
      void this.flow()?.deleteCustomTask(this.data.activeSheetTaskKey);
    },

    onToggleCustomForm() {
      this.flow()?.toggleCustomForm();
    },

    onAcknowledgePinnedNote() {
      void this.flow()?.acknowledgePinnedNote();
    },

    onCustomSubjectSelect(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.setCustomSubject(String(event.currentTarget.dataset.subject || "数学"));
    },

    onCustomTitleInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.flow()?.setCustomTitle(event.detail?.value || "");
    },

    onCustomMinutesSelect(event: WechatMiniprogram.BaseEvent) {
      this.flow()?.setCustomEstimatedMinutes(Number(event.currentTarget.dataset.minutes || 15));
    },

    onSubmitCustomTask() {
      void this.flow()?.submitCustomTask();
    }
  }
});
