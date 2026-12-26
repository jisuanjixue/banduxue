// Thin WeChat Mini Program component shell for the 30-second AI Daily Report drawer.
// All state transitions, dual-condition polling, voice session lifecycle, Habit Points
// preservation, and human-in-the-loop confirm-send logic live in modules/daily-report-flow.ts.

import { mountWechatDailyReportFlow } from "../../adapters/daily-report-wechat";
import {
  DailyReportDraftField,
  DailyReportFlow,
  DailyReportPhotoFlag,
  HabitPointRuleViewItem
} from "../../modules/daily-report-flow";
import {
  BundledGuideCardEntry,
  DailyReportRecord,
  StaffDailyReportPayload
} from "../../types/daily-report";
import { GuideCardModalTarget, MistakeRecordItem, MistakeStatus } from "../../types/mistake";

const DRAFT_FIELDS: ReadonlySet<string> = new Set<DailyReportDraftField>([
  "tutorNotes",
  "aiHighlight",
  "aiDetail",
  "aiAdvice"
]);

function parseDraftField(raw: unknown): DailyReportDraftField | null {
  const value = String(raw || "");
  return DRAFT_FIELDS.has(value) ? (value as DailyReportDraftField) : null;
}

function parsePhotoFlag(raw: unknown): DailyReportPhotoFlag | null {
  return raw === "is_handwriting_sample" || raw === "contains_mistake" ? raw : null;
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
    reportDate: {
      type: String,
      value: ""
    }
  },

  data: {
    loading: false,
    busy: false,
    generating: false,
    sending: false,
    recording: false,
    recordSeconds: 0,
    workspace: null as StaffDailyReportPayload | null,
    report: null as DailyReportRecord | null,
    isReadonly: false,
    isNonInCareReadonly: false,
    tutorNotes: "",
    aiHighlight: "",
    aiDetail: "",
    aiAdvice: "",
    mistakeEditorVisible: false,
    editingMistake: null as MistakeRecordItem | null,
    bundledGuideCards: [] as BundledGuideCardEntry[],
    guideCardsExpanded: false,
    guideCardModalVisible: false,
    guideCardMistake: null as GuideCardModalTarget | null,
    habitRulesView: [] as HabitPointRuleViewItem[],
    selectedHabitRuleIds: [] as number[],
    selectedHabitPointsTotal: 0,
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    attached() {
      const host = this as unknown as { _flow?: DailyReportFlow };
      host._flow = mountWechatDailyReportFlow(this);
      void host._flow.syncContext({
        visible: this.properties.visible,
        studentId: this.properties.studentId,
        reportDate: this.properties.reportDate
      });
    },
    detached() {
      const host = this as unknown as { _flow?: DailyReportFlow };
      host._flow?.dispose();
      host._flow = undefined;
    }
  },

  observers: {
    "visible, studentId, reportDate"(visible: boolean, studentId: number, reportDate: string) {
      void this.flow()?.syncContext({ visible, studentId, reportDate });
    }
  },

  methods: {
    flow(): DailyReportFlow | undefined {
      return (this as unknown as { _flow?: DailyReportFlow })._flow;
    },

    onClose() {
      this.flow()?.close();
    },

    onReportFieldInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const field = parseDraftField(event.currentTarget.dataset.field);
      if (field) {
        this.flow()?.setDraftField(field, event.detail?.value || "");
      }
    },

    onPreviewPhoto(event: WechatMiniprogram.BaseEvent) {
      void this.flow()?.previewPhoto(String(event.currentTarget.dataset.url || ""));
    },

    onAddPhoto() {
      void this.flow()?.addPhoto();
    },

    onTogglePhotoFlag(event: WechatMiniprogram.BaseEvent) {
      const photoId = Number(event.currentTarget.dataset.id || 0);
      const flag = parsePhotoFlag(event.currentTarget.dataset.field);
      if (photoId && flag) {
        void this.flow()?.togglePhotoFlag(photoId, flag);
      }
    },

    onRemovePhoto(event: WechatMiniprogram.BaseEvent) {
      const photoId = Number(event.currentTarget.dataset.id || 0);
      if (photoId) {
        void this.flow()?.removePhoto(photoId);
      }
    },

    onStartVoiceRecord() {
      void this.flow()?.startVoiceRecording();
    },

    onStopVoiceRecord() {
      this.flow()?.stopVoiceRecording();
    },

    onCancelVoiceRecord() {
      this.flow()?.cancelVoiceRecording();
    },

    onGenerateDraft() {
      void this.flow()?.generateDraft();
    },

    onApplyTemplate() {
      void this.flow()?.applyStandardTemplate();
    },

    onConfirmSend() {
      void this.flow()?.confirmSend();
    },

    onToggleHabitRule(event: WechatMiniprogram.BaseEvent) {
      const ruleId = Number(event.currentTarget.dataset.id || 0);
      if (ruleId) {
        this.flow()?.toggleHabitRule(ruleId);
      }
    },

    onShareSentReport() {
      this.flow()?.shareSentReport();
    },

    onStartDrawerMistakeEdit(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      if (mistakeId) {
        this.flow()?.openMistakeEditor(mistakeId);
      }
    },

    onCloseDrawerMistakeEdit() {
      this.flow()?.closeMistakeEditor();
    },

    onDrawerMistakeSaved() {
      void this.flow()?.syncAfterMistakeSaved();
    },

    onAdvanceDrawerMistakeStatus(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const nextStatus = String(event.currentTarget.dataset.nextStatus || "") as MistakeStatus;
      if (mistakeId && nextStatus) {
        void this.flow()?.advanceMistakeStatus(mistakeId, nextStatus);
      }
    },

    onToggleGuideCardsPreview() {
      this.flow()?.toggleGuideCardsPreview();
    },

    onOpenBundledGuideCardModal(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      if (mistakeId) {
        this.flow()?.openGuideCardModal(mistakeId);
      }
    },

    onCloseBundledGuideCardModal() {
      this.flow()?.closeGuideCardModal();
    },

    onBundledGuideCardUpdated() {
      void this.flow()?.syncAfterGuideCardUpdated();
    }
  }
});
