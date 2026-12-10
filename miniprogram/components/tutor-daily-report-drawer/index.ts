import { ApiClient, ApiRequestError } from "../../services/api";
import { DailyReportRecord, StaffDailyReportPayload } from "../../types/daily-report";
import { HabitPointRuleItem } from "../../types/incentive";
import { MistakeStatus, MistakeSubject } from "../../types/mistake";
import { buildDailyReportSharePayload } from "../../types/share";
import { formatIsoDate } from "../../utils/date";
import { MISTAKE_SUBJECT_EDIT_OPTIONS } from "../../utils/mistakes";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";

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
    mistakeSubjects: MISTAKE_SUBJECT_EDIT_OPTIONS,
    editingMistakeId: 0,
    editMistakeSubject: "数学" as MistakeSubject,
    editMistakeSummary: "",
    editMistakeTagsText: "",
    editMistakeCause: "",
    habitRulesView: [] as Array<HabitPointRuleItem & { selected: boolean }>,
    selectedHabitRuleIds: [] as number[],
    selectedHabitPointsTotal: 0,
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    detached() {
      this.cleanupRecorder(true);
      this.clearPollingTimer();
    }
  },

  observers: {
    "visible, studentId, reportDate"(visible: boolean, studentId: number) {
      const self = this as unknown as { _loadedKey?: string };
      if (visible && studentId > 0) {
        const nextKey = `${studentId}:${this.effectiveDate()}`;
        if (self._loadedKey !== nextKey) {
          self._loadedKey = nextKey;
          this.loadWorkspace();
        }
      } else if (!visible) {
        self._loadedKey = "";
        getComponentRequestGuard(this).invalidate();
        this.cleanupRecorder(true);
        this.clearPollingTimer();
      }
    }
  },

  methods: {
    effectiveDate(): string {
      return this.properties.reportDate || formatIsoDate(new Date());
    },

    clearPollingTimer() {
      const self = this as unknown as { _pollTimer?: number };
      if (self._pollTimer) {
        clearTimeout(self._pollTimer);
        self._pollTimer = undefined;
      }
    },

    hasInFlightMistakeExtraction(payload: StaffDailyReportPayload): boolean {
      return (payload.daily_report.photos || []).some((p) => {
        const st = p.mistake_extraction?.status;
        return st === "queued" || st === "processing";
      });
    },

    schedulePollIfGenerating(status: string, attempt = 0) {
      this.clearPollingTimer();
      const shouldPoll =
        status === "ai_generating" ||
        (this.data.workspace ? this.hasInFlightMistakeExtraction(this.data.workspace) : false);
      if (!shouldPoll || !this.properties.visible || attempt >= 12) {
        this.setData({ generating: false });
        return;
      }
      const targetStudentId = this.properties.studentId;
      const targetDate = this.effectiveDate();
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ generating: status === "ai_generating" });
      const self = this as unknown as { _pollTimer?: number };
      self._pollTimer = setTimeout(async () => {
        if (
          !this.properties.visible ||
          this.properties.studentId !== targetStudentId ||
          this.effectiveDate() !== targetDate
        ) {
          return;
        }
        try {
          const fresh = await ApiClient.fetchStaffDailyReport(targetStudentId, targetDate);
          if (
            !guard.isCurrent(token) ||
            !this.properties.visible ||
            this.properties.studentId !== targetStudentId ||
            this.effectiveDate() !== targetDate
          ) {
            return;
          }
          this.applyWorkspace(fresh, { preserveDraftText: status !== "ai_generating" });
          if (fresh.daily_report.status === "ai_generating" || this.hasInFlightMistakeExtraction(fresh)) {
            this.schedulePollIfGenerating(fresh.daily_report.status, attempt + 1);
          } else {
            this.setData({
              generating: false,
              noticeMessage:
                status === "ai_generating" && fresh.daily_report.status === "ready_for_review"
                  ? "AI 分学段日报草稿已生成，请人工核对并按需微调后点击确认发送。"
                  : this.data.noticeMessage
            });
            this.triggerEvent("updated");
          }
        } catch (_err) {
          if (guard.isCurrent(token)) {
            this.setData({ generating: false });
          }
        }
      }, 1500) as unknown as number;
    },

    cleanupRecorder(abortUpload = false) {
      const self = this as unknown as {
        _recTick?: number;
        _recorder?: WechatMiniprogram.RecorderManager;
        _abortRecording?: boolean;
      };
      if (abortUpload) {
        self._abortRecording = true;
      }
      if (self._recTick) {
        clearInterval(self._recTick);
        self._recTick = undefined;
      }
      if (this.data.recording && self._recorder) {
        try {
          self._recorder.stop();
        } catch (_err) {
          // Ignore recorder already-stopped errors on unmount
        }
      }
      this.setData({ recording: false, recordSeconds: 0 });
    },

    async loadWorkspace() {
      const studentId = this.properties.studentId;
      if (!studentId) {
        return;
      }
      const targetDate = this.effectiveDate();
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ loading: true, errorMessage: "", noticeMessage: "" });
      try {
        const payload = await ApiClient.fetchStaffDailyReport(studentId, targetDate);
        if (
          !guard.isCurrent(token) ||
          !this.properties.visible ||
          this.properties.studentId !== studentId ||
          this.effectiveDate() !== targetDate
        ) {
          return;
        }
        this.applyWorkspace(payload, { initialLoad: true });
        if (payload.daily_report.status === "ai_generating" || this.hasInFlightMistakeExtraction(payload)) {
          this.schedulePollIfGenerating(payload.daily_report.status);
        }
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载日报工作台失败")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    applyWorkspace(
      payload: StaffDailyReportPayload,
      options: { preserveDraftText?: boolean; initialLoad?: boolean } = {}
    ) {
      const rep = payload.daily_report;
      const nonInCare = payload.student.lifecycle_status !== "in_care";
      const isReadonly = rep.status === "sent" || nonInCare;
      const rules = payload.available_habit_rules || [];
      // Preserve in-drawer habit tag selections across AI generation, template apply, and polling
      // unless this is the initial load or the report has transitioned to sent.
      const useServerSelection = Boolean(options.initialLoad) || rep.status === "sent";
      const currentSelectedIds = useServerSelection
        ? rep.selected_habit_rule_ids || []
        : this.data.selectedHabitRuleIds;
      const selectedSet = new Set(currentSelectedIds);
      const habitRulesView = rules.map((r) => ({
        ...r,
        selected: selectedSet.has(r.id)
      }));
      const selectedHabitRuleIds = habitRulesView.filter((r) => r.selected).map((r) => r.id);
      const selectedHabitPointsTotal = habitRulesView
        .filter((r) => r.selected)
        .reduce((sum, r) => sum + r.points, 0);

      const baseUpdate: Record<string, unknown> = {
        workspace: payload,
        report: rep,
        isReadonly,
        isNonInCareReadonly: rep.status !== "sent" && nonInCare,
        habitRulesView,
        selectedHabitRuleIds,
        selectedHabitPointsTotal
      };
      if (!options.preserveDraftText) {
        baseUpdate.tutorNotes = rep.tutor_notes || "";
        baseUpdate.aiHighlight = rep.ai_highlight || "";
        baseUpdate.aiDetail = rep.ai_detail || "";
        baseUpdate.aiAdvice = rep.ai_advice || "";
      }
      this.setData(baseUpdate);
    },

    onStopPropagation() {
      // Keep taps inside the drawer from dismissing the backdrop
    },

    onClose() {
      this.cleanupRecorder(true);
      this.clearPollingTimer();
      this.triggerEvent("close");
    },

    onReportFieldInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const field = String(event.currentTarget.dataset.field || "");
      if (!field) {
        return;
      }
      this.setData({ [field]: event.detail?.value || "", errorMessage: "" });
    },

    onPreviewPhoto(event: WechatMiniprogram.BaseEvent) {
      const current = String(event.currentTarget.dataset.url || "");
      const urls = (this.data.report?.photos || [])
        .map((p) => p.signed_url || "")
        .filter((u) => u.length > 0);
      if (!current || urls.length === 0) {
        return;
      }
      wx.previewImage({ current, urls });
    },

    onAddPhoto() {
      const studentId = this.properties.studentId;
      if (!studentId || this.data.busy || this.data.isReadonly) {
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
            const payload = await ApiClient.uploadDailyReportPhoto(studentId, {
              report_date: this.effectiveDate(),
              filePath: tempFilePath
            });
            this.applyWorkspace(payload, { preserveDraftText: true });
            this.setData({ noticeMessage: "作业照片已加密保存，可按需点亮“设为书写样本”或“含错题”。" });
            this.triggerEvent("updated");
          } catch (error) {
            this.setData({
              errorMessage: error instanceof ApiRequestError ? error.message : "上传照片失败，请重试"
            });
          } finally {
            this.setData({ busy: false });
          }
        }
      });
    },

    async onTogglePhotoFlag(event: WechatMiniprogram.BaseEvent) {
      if (this.data.isReadonly || this.data.busy) {
        return;
      }
      const photoId = Number(event.currentTarget.dataset.id || 0);
      const field = String(event.currentTarget.dataset.field || "");
      const currentVal = Boolean(event.currentTarget.dataset.val);
      if (!photoId || !field) {
        return;
      }

      this.setData({ busy: true, errorMessage: "" });
      try {
        const body =
          field === "is_handwriting_sample"
            ? { is_handwriting_sample: !currentVal }
            : { contains_mistake: !currentVal };
        const payload = await ApiClient.updateDailyReportPhoto(
          this.properties.studentId,
          photoId,
          body
        );
        this.applyWorkspace(payload, { preserveDraftText: true });
        if (this.hasInFlightMistakeExtraction(payload)) {
          this.schedulePollIfGenerating(payload.daily_report.status);
        }
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "更新照片标记失败"
        });
      } finally {
        this.setData({ busy: false });
      }
    },

    async onRemovePhoto(event: WechatMiniprogram.BaseEvent) {
      const photoId = Number(event.currentTarget.dataset.id || 0);
      if (!photoId || this.data.busy || this.data.isReadonly) {
        return;
      }
      this.setData({ busy: true, errorMessage: "" });
      try {
        const payload = await ApiClient.deleteDailyReportPhoto(this.properties.studentId, photoId);
        this.applyWorkspace(payload, { preserveDraftText: true });
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "移除照片失败"
        });
      } finally {
        this.setData({ busy: false });
      }
    },

    onStartVoiceRecord() {
      if (this.data.busy || this.data.recording || this.data.isReadonly) {
        return;
      }
      const self = this as unknown as {
        _recTick?: number;
        _recorder?: WechatMiniprogram.RecorderManager;
        _abortRecording?: boolean;
      };
      self._abortRecording = false;

      const recorder = wx.getRecorderManager();
      self._recorder = recorder;
      recorder.onStop(async (res) => {
        if (self._recTick) {
          clearInterval(self._recTick);
          self._recTick = undefined;
        }
        this.setData({ recording: false, recordSeconds: 0 });
        if (self._abortRecording || !this.properties.visible || !res.tempFilePath) {
          return;
        }
        this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
        try {
          const payload = await ApiClient.uploadDailyReportVoice(this.properties.studentId, {
            report_date: this.effectiveDate(),
            filePath: res.tempFilePath
          });
          this.applyWorkspace(payload, { preserveDraftText: true });
          this.setData({ noticeMessage: "口语点评语音已私有保存，点击“AI 生成分学段草稿”自动转写润色。" });
        } catch (error) {
          this.setData({
            errorMessage: error instanceof ApiRequestError ? error.message : "上传语音失败，可改为直接输入要点"
          });
        } finally {
          this.setData({ busy: false });
        }
      });

      recorder.onError(() => {
        this.cleanupRecorder(true);
        this.setData({ errorMessage: "麦克风录音暂不可用，请检查权限或直接在下方输入简短要点。" });
      });

      this.setData({ recording: true, recordSeconds: 0, errorMessage: "", noticeMessage: "" });
      self._recTick = setInterval(() => {
        this.setData({ recordSeconds: this.data.recordSeconds + 1 });
      }, 1000) as unknown as number;

      recorder.start({ duration: 15000, format: "mp3" });
    },

    onStopVoiceRecord() {
      if (!this.data.recording) {
        return;
      }
      const self = this as unknown as { _recorder?: WechatMiniprogram.RecorderManager };
      self._recorder?.stop();
    },

    onCancelVoiceRecord() {
      if (!this.data.recording) {
        return;
      }
      this.cleanupRecorder(true);
    },

    async onGenerateDraft() {
      if (this.data.busy || this.data.isReadonly || !this.properties.studentId) {
        return;
      }
      this.setData({ busy: true, generating: true, errorMessage: "", noticeMessage: "" });
      try {
        const payload = await ApiClient.generateDailyReportDraft(this.properties.studentId, {
          report_date: this.effectiveDate(),
          tutor_notes: this.data.tutorNotes
        });
        this.applyWorkspace(payload);
        if (payload.daily_report.status === "ai_generating") {
          this.setData({ noticeMessage: "后台正在转写语音并生成分学段日报草稿，请稍候..." });
          this.schedulePollIfGenerating("ai_generating");
        } else if (payload.daily_report.status === "ready_for_review") {
          this.setData({
            generating: false,
            noticeMessage: "AI 分学段日报草稿已生成，请人工核对并按需微调后点击确认发送。"
          });
          this.triggerEvent("updated");
        } else {
          this.setData({ generating: false });
          this.triggerEvent("updated");
        }
      } catch (error) {
        this.setData({
          generating: false,
          errorMessage: error instanceof ApiRequestError ? error.message : "生成日报草稿失败，请套用标准模板"
        });
      } finally {
        this.setData({ busy: false });
      }
    },

    async onApplyTemplate() {
      if (this.data.busy || this.data.isReadonly || !this.properties.studentId) {
        return;
      }
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const payload = await ApiClient.applyDailyReportTemplate(
          this.properties.studentId,
          this.effectiveDate()
        );
        this.applyWorkspace(payload);
        this.setData({ noticeMessage: "已一键填入本学段标准评语模板，可微调后直接确认发送。" });
        this.triggerEvent("updated");
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "填入标准模板失败"
        });
      } finally {
        this.setData({ busy: false });
      }
    },

    async onConfirmSend() {
      if (this.data.busy || this.data.isReadonly || !this.properties.studentId) {
        return;
      }
      const highlight = this.data.aiHighlight.trim();
      const detail = this.data.aiDetail.trim();
      const advice = this.data.aiAdvice.trim();
      if (!highlight || !detail) {
        this.setData({ errorMessage: "请先完善“今日亮点”与“分科辅导详情”后再确认发送" });
        return;
      }

      this.setData({ busy: true, sending: true, errorMessage: "", noticeMessage: "" });
      try {
        const payload = await ApiClient.confirmSendDailyReport(this.properties.studentId, {
          report_date: this.effectiveDate(),
          ai_highlight: highlight,
          ai_detail: detail,
          ai_advice: advice,
          habit_rule_ids: this.data.selectedHabitRuleIds
        });
        this.applyWorkspace(payload, { initialLoad: true });
        const award = payload.habit_award;
        const badgeNames = (award?.newly_unlocked_badges || []).map((b) => `“${b.name}”`).join("、");
        let notice = "已人工确认发送！微信服务号模板消息已异步推往全体已绑定家长。";
        if (award && award.awarded_points > 0) {
          notice += ` 同步原子入账习惯积分 +${award.awarded_points} 分（当前余额 ${award.balance_after} 分）`;
          if (badgeNames) {
            notice += `，新点亮荣誉勋章 ${badgeNames}！`;
          } else {
            notice += "。";
          }
        }
        this.setData({ noticeMessage: notice });
        this.triggerEvent("updated");
      } catch (error) {
        this.setData({
          errorMessage: error instanceof ApiRequestError ? error.message : "发送每日学情日报失败"
        });
      } finally {
        this.setData({ busy: false, sending: false });
      }
    },

    onToggleHabitRule(event: WechatMiniprogram.BaseEvent) {
      if (this.data.isReadonly || this.data.busy) {
        return;
      }
      const ruleId = Number(event.currentTarget.dataset.id || 0);
      if (!ruleId) {
        return;
      }
      const nextView = this.data.habitRulesView.map((r) =>
        r.id === ruleId ? { ...r, selected: !r.selected } : r
      );
      const selectedHabitRuleIds = nextView.filter((r) => r.selected).map((r) => r.id);
      const selectedHabitPointsTotal = nextView
        .filter((r) => r.selected)
        .reduce((sum, r) => sum + r.points, 0);
      this.setData({
        habitRulesView: nextView,
        selectedHabitRuleIds,
        selectedHabitPointsTotal
      });
    },

    onShareSentReport() {
      const shareCard = this.data.workspace?.share_card;
      if (!shareCard) {
        return;
      }
      // Close the high z-index drawer first so the workspace share sheet renders on top.
      this.onClose();
      this.triggerEvent("openshare", { payload: buildDailyReportSharePayload(shareCard) });
    },

    onStartDrawerMistakeEdit(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const target = (this.data.report?.extracted_mistakes || []).find((m) => m.id === id);
      if (!target) {
        return;
      }
      this.setData({
        editingMistakeId: target.id,
        editMistakeSubject: target.subject,
        editMistakeSummary: target.question_summary,
        editMistakeTagsText: (target.knowledge_tags || []).join("，"),
        editMistakeCause: target.cause_diagnosis,
        errorMessage: ""
      });
    },

    onCancelDrawerMistakeEdit() {
      this.setData({ editingMistakeId: 0 });
    },

    onPickDrawerMistakeSubject(event: WechatMiniprogram.BaseEvent) {
      const sub = String(event.currentTarget.dataset.subject || "数学") as MistakeSubject;
      this.setData({ editMistakeSubject: sub });
    },

    async onSaveDrawerMistakeEdit() {
      const mistakeId = this.data.editingMistakeId;
      const studentId = this.properties.studentId;
      if (!mistakeId || !studentId || this.data.busy) {
        return;
      }
      const summary = this.data.editMistakeSummary.trim();
      const cause = this.data.editMistakeCause.trim();
      const tags = this.data.editMistakeTagsText
        .split(/[,，、;\n]+/)
        .map((t) => t.trim())
        .filter((t) => t.length > 0);
      if (!summary || !cause || tags.length === 0) {
        this.setData({ errorMessage: "请完整填写错题题干摘要、知识点标签与错因诊断" });
        return;
      }

      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        await ApiClient.updateStaffMistake(studentId, mistakeId, {
          subject: this.data.editMistakeSubject,
          question_summary: summary,
          knowledge_tags: tags,
          cause_diagnosis: cause
        });
        const fresh = await ApiClient.fetchStaffDailyReport(studentId, this.effectiveDate());
        this.applyWorkspace(fresh, { preserveDraftText: true });
        this.setData({ editingMistakeId: 0, noticeMessage: "已同步修正本份日报关联的错题记录。" });
      } catch (error) {
        this.setData({ errorMessage: formatApiError(error, "保存错题修正失败") });
      } finally {
        this.setData({ busy: false });
      }
    },

    async onAdvanceDrawerMistakeStatus(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const nextStatus = String(event.currentTarget.dataset.nextStatus || "") as MistakeStatus;
      const studentId = this.properties.studentId;
      if (!mistakeId || !nextStatus || !studentId || this.data.busy) {
        return;
      }
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const { mistake } = await ApiClient.updateStaffMistakeStatus(studentId, mistakeId, nextStatus);
        const fresh = await ApiClient.fetchStaffDailyReport(studentId, this.effectiveDate());
        this.applyWorkspace(fresh, { preserveDraftText: true });
        this.setData({ noticeMessage: `已将该错题状态更新为“${mistake.status_label}”。` });
      } catch (error) {
        this.setData({ errorMessage: formatApiError(error, "推进错题状态失败") });
      } finally {
        this.setData({ busy: false });
      }
    }
  }
});
