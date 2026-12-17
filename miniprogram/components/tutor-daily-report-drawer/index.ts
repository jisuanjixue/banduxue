import { ApiClient } from "../../services/api";
import {
  BundledGuideCardEntry,
  DailyReportRecord,
  StaffDailyReportPayload
} from "../../types/daily-report";
import { HabitPointRuleItem } from "../../types/incentive";
import { MistakeRecordItem, MistakeStatus } from "../../types/mistake";
import { buildDailyReportSharePayload } from "../../types/share";
import { formatIsoDate } from "../../utils/date";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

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
    guideCardMistake: null as MistakeRecordItem | null,
    habitRulesView: [] as Array<HabitPointRuleItem & { selected: boolean }>,
    selectedHabitRuleIds: [] as number[],
    selectedHabitPointsTotal: 0,
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    detached() {
      this.cleanupRecorder(true);
      getComponentAsyncController(this).dispose();
    }
  },

  observers: {
    "visible, studentId, reportDate"(visible: boolean, studentId: number) {
      const self = this as unknown as { _loadedKey?: string };
      if (visible && studentId > 0) {
        const nextKey = `${studentId}:${this.effectiveDate()}`;
        if (self._loadedKey !== nextKey) {
          self._loadedKey = nextKey;
          this.setData({ busy: false, generating: false, sending: false });
          this.loadWorkspace();
        }
      } else if (!visible) {
        self._loadedKey = "";
        this.cleanupRecorder(true);
        getComponentAsyncController(this).dispose();
        this.setData({
          loading: false,
          busy: false,
          generating: false,
          sending: false,
          mistakeEditorVisible: false,
          editingMistake: null,
          bundledGuideCards: [],
          guideCardsExpanded: false,
          guideCardModalVisible: false,
          guideCardMistake: null
        });
      }
    }
  },

  methods: {
    effectiveDate(): string {
      return this.properties.reportDate || formatIsoDate(new Date());
    },

    contextKey(): string {
      return this.properties.visible && this.properties.studentId > 0
        ? `${this.properties.studentId}:${this.effectiveDate()}`
        : "";
    },

    hasInFlightMistakeExtraction(payload: StaffDailyReportPayload): boolean {
      return (payload.daily_report.photos || []).some((p) => {
        const st = p.mistake_extraction?.status;
        return st === "queued" || st === "processing";
      });
    },

    schedulePollIfGenerating(status: string) {
      const shouldPoll =
        status === "ai_generating" ||
        (this.data.workspace ? this.hasInFlightMistakeExtraction(this.data.workspace) : false);
      if (!shouldPoll || !this.properties.visible) {
        getComponentAsyncController(this).stopPolling();
        this.setData({ generating: false });
        return;
      }

      const targetStudentId = this.properties.studentId;
      const targetDate = this.effectiveDate();
      let wasGenerating = status === "ai_generating";
      this.setData({ generating: wasGenerating });

      getComponentAsyncController(this).poll({
        getContextKey: () => this.contextKey(),
        tick: () => ApiClient.fetchStaffDailyReport(targetStudentId, targetDate),
        shouldContinue: (fresh) =>
          fresh.daily_report.status === "ai_generating" || this.hasInFlightMistakeExtraction(fresh),
        onTick: (fresh) => {
          this.applyWorkspace(fresh, { preserveDraftText: !wasGenerating });
          const stillGenerating = fresh.daily_report.status === "ai_generating";
          this.setData({ generating: stillGenerating });
          if (wasGenerating && !stillGenerating) {
            wasGenerating = false;
            if (fresh.daily_report.status === "ready_for_review") {
              this.setData({
                noticeMessage: "AI 分学段日报草稿已生成，请人工核对并按需微调后点击确认发送。"
              });
            }
          }
        },
        onComplete: () => {
          this.setData({ generating: false });
          this.triggerEvent("updated");
        },
        onError: () => {
          this.setData({ generating: false });
        },
        onTimeout: () => {
          this.setData({
            generating: false,
            noticeMessage: "AI 仍在后台处理中，可点击“重试 AI 生成”或直接套用标准评语模板。"
          });
        }
      });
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
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ loading: true, errorMessage: "", noticeMessage: "" }),
        task: () => ApiClient.fetchStaffDailyReport(studentId, targetDate),
        onSuccess: (payload) => {
          this.applyWorkspace(payload, { initialLoad: true });
          if (payload.daily_report.status === "ai_generating" || this.hasInFlightMistakeExtraction(payload)) {
            this.schedulePollIfGenerating(payload.daily_report.status);
          }
        },
        onError: (error) => {
          this.setData({ errorMessage: formatApiError(error, "加载日报工作台失败") });
        },
        onFinally: () => this.setData({ loading: false })
      });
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
        bundledGuideCards: payload.bundled_guide_cards || [],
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

    async runBusyAction<T>(
      task: () => Promise<T>,
      onSuccess: (result: T) => void,
      fallbackError: string
    ) {
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
        task,
        onSuccess,
        onError: (error) => this.setData({ errorMessage: formatApiError(error, fallbackError) }),
        onFinally: () => this.setData({ busy: false })
      });
    },

    onClose() {
      this.cleanupRecorder(true);
      getComponentAsyncController(this).dispose();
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
      const targetDate = this.effectiveDate();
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
          if (!tempFilePath || this.contextKey() !== `${studentId}:${targetDate}`) {
            return;
          }
          await this.runBusyAction(
            () =>
              ApiClient.uploadDailyReportPhoto(studentId, {
                report_date: targetDate,
                filePath: tempFilePath
              }),
            (payload) => {
              this.applyWorkspace(payload, { preserveDraftText: true });
              this.setData({ noticeMessage: "作业照片已加密保存，可按需点亮“设为书写样本”或“含错题”。" });
              this.triggerEvent("updated");
            },
            "上传照片失败，请重试"
          );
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
      const studentId = this.properties.studentId;
      if (!photoId || !field || !studentId) {
        return;
      }

      const body =
        field === "is_handwriting_sample"
          ? { is_handwriting_sample: !currentVal }
          : { contains_mistake: !currentVal };

      await this.runBusyAction(
        () => ApiClient.updateDailyReportPhoto(studentId, photoId, body),
        (payload) => {
          this.applyWorkspace(payload, { preserveDraftText: true });
          if (this.hasInFlightMistakeExtraction(payload)) {
            this.schedulePollIfGenerating(payload.daily_report.status);
          }
        },
        "更新照片标记失败"
      );
    },

    async onRemovePhoto(event: WechatMiniprogram.BaseEvent) {
      const photoId = Number(event.currentTarget.dataset.id || 0);
      const studentId = this.properties.studentId;
      if (!photoId || !studentId || this.data.busy || this.data.isReadonly) {
        return;
      }
      await this.runBusyAction(
        () => ApiClient.deleteDailyReportPhoto(studentId, photoId),
        (payload) => {
          this.applyWorkspace(payload, { preserveDraftText: true });
        },
        "移除照片失败"
      );
    },

    onStartVoiceRecord() {
      if (this.data.busy || this.data.recording || this.data.isReadonly) {
        return;
      }
      const studentId = this.properties.studentId;
      const targetDate = this.effectiveDate();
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
        if (
          self._abortRecording ||
          !res.tempFilePath ||
          this.contextKey() !== `${studentId}:${targetDate}`
        ) {
          return;
        }
        await this.runBusyAction(
          () =>
            ApiClient.uploadDailyReportVoice(studentId, {
              report_date: targetDate,
              filePath: res.tempFilePath
            }),
          (payload) => {
            this.applyWorkspace(payload, { preserveDraftText: true });
            this.setData({ noticeMessage: "口语点评语音已私有保存，点击“AI 生成分学段草稿”自动转写润色。" });
          },
          "上传语音失败，可改为直接输入要点"
        );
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
      const studentId = this.properties.studentId;
      if (this.data.busy || this.data.isReadonly || !studentId) {
        return;
      }
      const targetDate = this.effectiveDate();
      const notes = this.data.tutorNotes;
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ busy: true, generating: true, errorMessage: "", noticeMessage: "" }),
        task: () =>
          ApiClient.generateDailyReportDraft(studentId, {
            report_date: targetDate,
            tutor_notes: notes
          }),
        onSuccess: (payload) => {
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
        },
        onError: (error) => {
          this.setData({
            generating: false,
            errorMessage: formatApiError(error, "生成日报草稿失败，请套用标准模板")
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    async onApplyTemplate() {
      const studentId = this.properties.studentId;
      if (this.data.busy || this.data.isReadonly || !studentId) {
        return;
      }
      const targetDate = this.effectiveDate();
      await this.runBusyAction(
        () => ApiClient.applyDailyReportTemplate(studentId, targetDate),
        (payload) => {
          this.applyWorkspace(payload);
          this.setData({ generating: false, noticeMessage: "已一键填入本学段标准评语模板，可微调后直接确认发送。" });
          this.triggerEvent("updated");
        },
        "填入标准模板失败"
      );
    },

    async onConfirmSend() {
      const studentId = this.properties.studentId;
      if (this.data.busy || this.data.isReadonly || !studentId) {
        return;
      }
      const highlight = this.data.aiHighlight.trim();
      const detail = this.data.aiDetail.trim();
      const advice = this.data.aiAdvice.trim();
      if (!highlight || !detail) {
        this.setData({ errorMessage: "请先完善“今日亮点”与“分科辅导详情”后再确认发送" });
        return;
      }

      const targetDate = this.effectiveDate();
      const ruleIds = this.data.selectedHabitRuleIds;
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ busy: true, sending: true, errorMessage: "", noticeMessage: "" }),
        task: () =>
          ApiClient.confirmSendDailyReport(studentId, {
            report_date: targetDate,
            ai_highlight: highlight,
            ai_detail: detail,
            ai_advice: advice,
            habit_rule_ids: ruleIds
          }),
        onSuccess: (payload) => {
          this.applyWorkspace(payload, { initialLoad: true });
          const award = payload.habit_award;
          const badgeNames = (award?.newly_unlocked_badges || []).map((b) => `“${b.name}”`).join("、");
          const releasedGuides = payload.published_guide_card_count || 0;
          let notice = "已人工确认发送！微信服务号模板消息已异步推往全体已绑定家长。";
          if (releasedGuides > 0) {
            notice += ` 同步打包放行 ${releasedGuides} 张防剧透启发式讲题卡（家长端参考答案默认折叠）。`;
          }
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
        },
        onError: (error) => {
          this.setData({ errorMessage: formatApiError(error, "发送每日学情日报失败") });
        },
        onFinally: () => this.setData({ busy: false, sending: false })
      });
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
        mistakeEditorVisible: true,
        editingMistake: target,
        errorMessage: ""
      });
    },

    onCloseDrawerMistakeEdit() {
      this.setData({ mistakeEditorVisible: false, editingMistake: null });
    },

    async onDrawerMistakeSaved() {
      const studentId = this.properties.studentId;
      this.setData({ mistakeEditorVisible: false, editingMistake: null });
      if (!studentId) {
        return;
      }
      const targetDate = this.effectiveDate();
      await this.runBusyAction(
        () => ApiClient.fetchStaffDailyReport(studentId, targetDate),
        (fresh) => {
          this.applyWorkspace(fresh, { preserveDraftText: true });
          this.setData({ noticeMessage: "已同步修正本份日报关联的错题记录。" });
        },
        "刷新日报错题记录失败"
      );
    },

    async onAdvanceDrawerMistakeStatus(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      const nextStatus = String(event.currentTarget.dataset.nextStatus || "") as MistakeStatus;
      const studentId = this.properties.studentId;
      if (!mistakeId || !nextStatus || !studentId || this.data.busy) {
        return;
      }
      const targetDate = this.effectiveDate();
      await this.runBusyAction(
        async () => {
          const { mistake } = await ApiClient.updateStaffMistakeStatus(studentId, mistakeId, nextStatus);
          const fresh = await ApiClient.fetchStaffDailyReport(studentId, targetDate);
          return { mistake, fresh };
        },
        ({ mistake, fresh }) => {
          this.applyWorkspace(fresh, { preserveDraftText: true });
          this.setData({ noticeMessage: `已将该错题状态更新为“${mistake.status_label}”。` });
        },
        "推进错题状态失败"
      );
    },

    onToggleGuideCardsPreview() {
      this.setData({ guideCardsExpanded: !this.data.guideCardsExpanded });
    },

    onOpenBundledGuideCardModal(event: WechatMiniprogram.BaseEvent) {
      const mistakeId = Number(event.currentTarget.dataset.id || 0);
      if (!mistakeId) {
        return;
      }
      const fromExtracted = (this.data.report?.extracted_mistakes || []).find(
        (m) => m.id === mistakeId
      );
      const fromBundled = this.data.bundledGuideCards.find((b) => b.mistake_id === mistakeId);
      const student = this.data.workspace?.student;
      const targetMistake: MistakeRecordItem | null =
        fromExtracted ||
        (fromBundled && student
          ? ({
              id: fromBundled.mistake_id,
              student_id: student.id,
              campus_id: student.campus_id,
              daily_report_id: this.data.report?.id || null,
              daily_report_photo_id: null,
              mistake_extraction_id: null,
              recorded_date: this.effectiveDate(),
              grade: student.grade,
              subject: fromBundled.subject as MistakeRecordItem["subject"],
              question_summary: fromBundled.question_summary,
              knowledge_tags: fromBundled.knowledge_tags,
              cause_diagnosis: "",
              status: "pending_correction",
              status_label: "待订正",
              next_status: "corrected_on_site",
              next_status_label: "推进为：当场已订正",
              status_updated_at: null,
              status_updated_time_label: null,
              status_updated_by_name: null,
              updated_by_name: null,
              source: "manual",
              source_label: "错题记录",
              source_media_asset_id: null,
              source_photo: null,
              created_at: null,
              updated_at: null,
              guide_card: fromBundled.guide_card
            } as MistakeRecordItem)
          : null);
      if (!targetMistake) {
        return;
      }
      this.setData({
        guideCardModalVisible: true,
        guideCardMistake: targetMistake
      });
    },

    onCloseBundledGuideCardModal() {
      this.setData({
        guideCardModalVisible: false,
        guideCardMistake: null
      });
    },

    async onBundledGuideCardUpdated() {
      const studentId = this.properties.studentId;
      if (!studentId) {
        return;
      }
      const targetDate = this.effectiveDate();
      await this.runBusyAction(
        () => ApiClient.fetchStaffDailyReport(studentId, targetDate),
        (fresh) => {
          this.applyWorkspace(fresh, { preserveDraftText: true });
          this.setData({ noticeMessage: "已更新讲题卡微调内容，确认发送日报时将随单一并放行。" });
        },
        "刷新讲题卡预览失败"
      );
    }
  }
});
