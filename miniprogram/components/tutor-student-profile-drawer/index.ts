import { ApiClient, ApiRequestError } from "../../services/api";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";
import {
  AiObservationItem,
  AuditedKnowledgeSnapshot,
  AuditedObservationTrace,
  FeedbackTypeOption,
  KnowledgeSnapshotItem,
  ProfileFeedbackType,
  ProfileRevisionItem,
  StaffTutoringProfilePayload,
  TutoringProfileAiZone,
  TutoringProfileManualZone
} from "../../types/tutoring-profile";

type ProfileSectionTab = "manual" | "ai" | "l2";

const DEFAULT_FEEDBACK_TYPES: FeedbackTypeOption[] = [
  { code: "inaccurate", label: "判断有偏差" },
  { code: "outdated", label: "情况已变化" },
  { code: "supplement", label: "补充线下观察" },
  { code: "resolved", label: "该问题已改善" }
];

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
    }
  },

  data: {
    activeTab: "manual" as ProfileSectionTab,
    loading: false,
    savingManual: false,
    submittingFeedback: false,
    loadingAudit: false,
    readonlyFrozen: false,
    studentMeta: "",
    manualZone: null as TutoringProfileManualZone | null,
    aiZone: null as TutoringProfileAiZone | null,
    l2Snapshots: [] as KnowledgeSnapshotItem[],
    availableFeedbackTypes: DEFAULT_FEEDBACK_TYPES as FeedbackTypeOption[],
    manualNotesDraft: "",
    changeReasonDraft: "",
    manualNotesLength: 0,
    manualErrorMessage: "",
    showRevisions: false,
    revisions: [] as ProfileRevisionItem[],
    versionConflict: false,
    activeFeedbackKey: "",
    feedbackType: "inaccurate" as ProfileFeedbackType,
    correctionNoteDraft: "",
    feedbackErrorMessage: "",
    auditPanelVisible: false,
    auditTitle: "",
    activeAuditTrace: null as AuditedObservationTrace | null,
    activeAuditSnapshot: null as AuditedKnowledgeSnapshot | null,
    noticeMessage: "",
    errorMessage: ""
  },

  observers: {
    "visible, studentId": function (visible: boolean, studentId: number) {
      if (visible && studentId > 0) {
        this.loadProfile(studentId);
      } else if (!visible) {
        this.setData({
          activeTab: "manual",
          activeFeedbackKey: "",
          correctionNoteDraft: "",
          manualErrorMessage: "",
          feedbackErrorMessage: "",
          auditPanelVisible: false,
          activeAuditTrace: null,
          activeAuditSnapshot: null,
          versionConflict: false,
          noticeMessage: "",
          errorMessage: ""
        });
      }
    }
  },

  methods: {
    async loadProfile(studentId: number, keepNotice = false) {
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({
        loading: true,
        errorMessage: "",
        manualErrorMessage: "",
        feedbackErrorMessage: "",
        versionConflict: false,
        noticeMessage: keepNotice ? this.data.noticeMessage : ""
      });
      try {
        const payload = await ApiClient.fetchStaffTutoringProfile(studentId);
        if (!guard.isCurrent(token)) {
          return;
        }
        this.applyProfilePayload(payload);
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载学员辅学画像失败，请稍后重试")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    applyProfilePayload(payload: StaffTutoringProfilePayload) {
      const manualNotes = payload.manual_zone?.manual_notes || "";
      const student = payload.student;
      const studentMeta = student
        ? `${student.school_class_name} · ${student.care_group_name}`
        : "";

      this.setData({
        readonlyFrozen: Boolean(payload.readonly_frozen),
        studentMeta,
        manualZone: payload.manual_zone,
        aiZone: payload.ai_zone,
        l2Snapshots: payload.l2_snapshots || [],
        availableFeedbackTypes:
          payload.available_feedback_types && payload.available_feedback_types.length > 0
            ? payload.available_feedback_types
            : DEFAULT_FEEDBACK_TYPES,
        manualNotesDraft: manualNotes,
        manualNotesLength: manualNotes.length,
        changeReasonDraft: "",
        revisions: payload.manual_zone?.revisions || [],
        versionConflict: false
      });
    },

    onClose() {
      this.triggerEvent("close");
    },

    onSwitchTab(event: WechatMiniprogram.TouchEvent) {
      const tab = String(event.currentTarget.dataset.tab || "");
      if (tab !== "manual" && tab !== "ai" && tab !== "l2") {
        return;
      }
      // 切换分段时同步收起上一视图展开的证据链面板，避免跨区混淆
      this.setData({
        activeTab: tab,
        auditPanelVisible: false,
        activeAuditTrace: null,
        activeAuditSnapshot: null
      });
    },

    onManualNotesInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const value = String(event.detail?.value || "");
      this.setData({
        manualNotesDraft: value,
        manualNotesLength: value.length,
        manualErrorMessage: "",
        errorMessage: "",
        noticeMessage: ""
      });
    },

    onChangeReasonInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.setData({
        changeReasonDraft: String(event.detail?.value || ""),
        manualErrorMessage: ""
      });
    },

    onToggleRevisions() {
      this.setData({ showRevisions: !this.data.showRevisions });
    },

    async onSaveManualNotes() {
      const studentId = this.data.studentId;
      const manualZone = this.data.manualZone;
      if (!studentId || !manualZone || this.data.savingManual || this.data.readonlyFrozen) {
        return;
      }
      if (this.data.manualNotesDraft.length > manualZone.max_length) {
        this.setData({
          manualErrorMessage: `老师人工固定备注最多 ${manualZone.max_length} 字`
        });
        return;
      }

      this.setData({
        savingManual: true,
        manualErrorMessage: "",
        errorMessage: "",
        noticeMessage: "",
        versionConflict: false
      });
      try {
        const payload = await ApiClient.updateStaffManualNotes(studentId, {
          manual_notes: this.data.manualNotesDraft,
          expected_lock_version: manualZone.lock_version,
          change_reason: this.data.changeReasonDraft.trim() || undefined
        });
        this.applyProfilePayload(payload);
        this.setData({
          manualErrorMessage: "",
          noticeMessage: `已保存老师人工固定备注（v${payload.manual_zone.lock_version}），修订日志已留档。`
        });
        this.triggerEvent("updated");
      } catch (error) {
        if (error instanceof ApiRequestError && error.code === "stale_manual_notes_version") {
          this.setData({
            versionConflict: true,
            manualErrorMessage: error.message || "备注已被同事更新，请点击拉取最新版本后重新保存。"
          });
        } else {
          this.setData({
            manualErrorMessage: formatApiError(error, "保存老师人工固定备注失败，请稍后重试")
          });
        }
      } finally {
        this.setData({ savingManual: false });
      }
    },

    onReloadLatestVersion() {
      if (this.data.studentId > 0) {
        this.loadProfile(this.data.studentId);
      }
    },

    onOpenFeedbackForm(event: WechatMiniprogram.TouchEvent) {
      if (this.data.readonlyFrozen) {
        return;
      }
      const key = String(event.currentTarget.dataset.key || "");
      if (!key) {
        return;
      }
      const closing = this.data.activeFeedbackKey === key;
      this.setData({
        activeFeedbackKey: closing ? "" : key,
        feedbackType: "inaccurate",
        correctionNoteDraft: "",
        feedbackErrorMessage: "",
        errorMessage: ""
      });
    },

    onSelectFeedbackType(event: WechatMiniprogram.TouchEvent) {
      const code = String(event.currentTarget.dataset.code || "inaccurate") as ProfileFeedbackType;
      this.setData({ feedbackType: code, feedbackErrorMessage: "" });
    },

    onCorrectionNoteInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.setData({
        correctionNoteDraft: String(event.detail?.value || ""),
        feedbackErrorMessage: "",
        errorMessage: ""
      });
    },

    async onSubmitFeedback() {
      const studentId = this.data.studentId;
      const key = this.data.activeFeedbackKey;
      const note = this.data.correctionNoteDraft.trim();
      if (!studentId || !key || this.data.submittingFeedback || this.data.readonlyFrozen) {
        return;
      }
      if (!note) {
        this.setData({ feedbackErrorMessage: "请填写具体的线下纠偏说明后再提交" });
        return;
      }

      this.setData({
        submittingFeedback: true,
        feedbackErrorMessage: "",
        errorMessage: "",
        noticeMessage: ""
      });
      try {
        const payload = await ApiClient.submitStaffProfileFeedback(studentId, {
          insight_key: key,
          feedback_type: this.data.feedbackType,
          correction_note: note
        });
        this.applyProfilePayload(payload);
        this.setData({
          activeFeedbackKey: "",
          correctionNoteDraft: "",
          feedbackErrorMessage: "",
          noticeMessage: "纠偏事实已写入 L1 审计流水并标记当前观察，下次周度刷新将自动吸收。"
        });
      } catch (error) {
        this.setData({
          feedbackErrorMessage: formatApiError(error, "提交纠偏反馈失败，请稍后重试")
        });
      } finally {
        this.setData({ submittingFeedback: false });
      }
    },

    async onInspectObservationAudit(event: WechatMiniprogram.TouchEvent) {
      const studentId = this.data.studentId;
      const key = String(event.currentTarget.dataset.key || "");
      if (!studentId || !key || this.data.loadingAudit) {
        return;
      }
      const matched = (this.data.aiZone?.observations || []).find(
        (item: AiObservationItem) => item.key === key
      );

      this.setData({
        loadingAudit: true,
        auditPanelVisible: true,
        auditTitle: matched ? `证据链溯源 · ${matched.title}` : "L3 → L2 → L1 证据链溯源",
        activeAuditTrace: null,
        activeAuditSnapshot: null,
        errorMessage: ""
      });
      try {
        const audit = await ApiClient.fetchStaffLearningMemoryAudit(studentId, {
          insight_key: key
        });
        this.setData({
          activeAuditTrace: audit.l3_profile.observations_trace[0] || null
        });
      } catch (error) {
        this.setData({
          errorMessage: formatApiError(error, "加载 L3 → L2 → L1 证据链失败，请重试"),
          auditPanelVisible: false
        });
      } finally {
        this.setData({ loadingAudit: false });
      }
    },

    async onInspectSnapshotAudit(event: WechatMiniprogram.TouchEvent) {
      const studentId = this.data.studentId;
      const snapshotId = Number(event.currentTarget.dataset.id || 0);
      const label = String(event.currentTarget.dataset.label || "");
      if (!studentId || !snapshotId || this.data.loadingAudit) {
        return;
      }

      this.setData({
        loadingAudit: true,
        auditPanelVisible: true,
        auditTitle: label ? `L2 → L1 证据链 · ${label}` : "L2 → L1 证据链溯源",
        activeAuditTrace: null,
        activeAuditSnapshot: null,
        errorMessage: ""
      });
      try {
        const audit = await ApiClient.fetchStaffLearningMemoryAudit(studentId, {
          snapshot_id: snapshotId
        });
        this.setData({
          activeAuditSnapshot: audit.l2_snapshots[0] || null
        });
      } catch (error) {
        this.setData({
          errorMessage: formatApiError(error, "加载知识点 L1 证据明细失败，请重试"),
          auditPanelVisible: false
        });
      } finally {
        this.setData({ loadingAudit: false });
      }
    },

    onCloseAuditPanel() {
      this.setData({
        auditPanelVisible: false,
        activeAuditTrace: null,
        activeAuditSnapshot: null
      });
    }
  }
});
