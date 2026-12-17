import { ApiClient } from "../../services/api";
import { MistakeGuideCardItem, MistakeRecordItem } from "../../types/mistake";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

const MAX_STEP_LENGTH = 500;
const MAX_ANSWER_LENGTH = 600;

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
    mistake: {
      type: Object,
      value: undefined
    }
  },

  data: {
    loading: false,
    busy: false,
    subtitleText: "",
    mistakeInfo: null as MistakeRecordItem | null,
    guideCard: null as MistakeGuideCardItem | null,
    isInFlight: false,
    canEdit: false,
    canRetry: false,
    showFooter: false,
    answerExpanded: false,
    formStep1: "",
    formStep2: "",
    formStep3: "",
    formFoldedAnswer: "",
    step1Length: 0,
    step2Length: 0,
    step3Length: 0,
    answerLength: 0,
    step1Error: "",
    step2Error: "",
    step3Error: "",
    answerError: "",
    noticeMessage: "",
    errorMessage: ""
  },

  observers: {
    "visible, studentId, mistake"(visible: boolean) {
      if (!visible) {
        getComponentAsyncController(this).dispose();
        this.setData({
          loading: false,
          busy: false,
          noticeMessage: "",
          errorMessage: "",
          step1Error: "",
          step2Error: "",
          step3Error: "",
          answerError: ""
        });
        return;
      }
      this.openAndLoad();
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
      const item = this.currentMistake();
      if (!this.properties.visible || this.properties.studentId <= 0 || !item) {
        return "";
      }
      return `${this.properties.studentId}:${item.id}`;
    },

    isCardInFlight(card: MistakeGuideCardItem | null): boolean {
      return Boolean(card && (card.status === "queued" || card.status === "generating"));
    },

    applyCardState(card: MistakeGuideCardItem | null, mistakeInfo?: MistakeRecordItem | null) {
      const inFlight = this.isCardInFlight(card);
      const canEdit = Boolean(card && (card.can_edit ?? (card.status === "draft" || card.status === "ai_fallback")));
      const canRetry = Boolean(card && (card.can_retry ?? (card.status === "ai_fallback" || card.status === "draft")));
      const step1 = card?.step1_focus || "";
      const step2 = card?.step2_hint || "";
      const step3 = card?.step3_mini_check || "";
      const answer = card?.folded_answer || "";
      const patch: Record<string, unknown> = {
        guideCard: card,
        isInFlight: inFlight,
        canEdit,
        canRetry,
        showFooter: !inFlight && (!card || canEdit),
        formStep1: step1,
        formStep2: step2,
        formStep3: step3,
        formFoldedAnswer: answer,
        step1Length: step1.length,
        step2Length: step2.length,
        step3Length: step3.length,
        answerLength: answer.length,
        step1Error: "",
        step2Error: "",
        step3Error: "",
        answerError: ""
      };
      if (mistakeInfo) {
        patch.mistakeInfo = mistakeInfo;
      }
      this.setData(patch);
    },

    async openAndLoad() {
      const item = this.currentMistake();
      const studentId = this.properties.studentId;
      if (!item || !studentId) {
        return;
      }

      const subtitle = this.properties.studentName
        ? `${this.properties.studentName} · ${item.subject}错题引导`
        : `${item.subject}错题引导`;

      this.setData({
        subtitleText: subtitle,
        mistakeInfo: item,
        answerExpanded: false,
        noticeMessage: "",
        errorMessage: ""
      });

      if (item.guide_card) {
        this.applyCardState(item.guide_card, item);
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ loading: !item.guide_card, errorMessage: "" }),
        task: () => ApiClient.fetchStaffMistakeGuideCard(studentId, item.id),
        onSuccess: (payload) => {
          this.applyCardState(payload.guide_card, payload.mistake || item);
          if (this.isCardInFlight(payload.guide_card)) {
            this.scheduleCardPoll(studentId, item.id);
          }
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "读取防剧透启发式讲题卡失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ loading: false })
      });
    },

    scheduleCardPoll(studentId: number, mistakeId: number) {
      getComponentAsyncController(this).poll({
        getContextKey: () => this.contextKey(),
        tick: () => ApiClient.fetchStaffMistakeGuideCard(studentId, mistakeId),
        shouldContinue: (payload) => this.isCardInFlight(payload.guide_card),
        onTick: (payload) => {
          this.applyCardState(payload.guide_card, payload.mistake || this.data.mistakeInfo);
          if (!this.isCardInFlight(payload.guide_card)) {
            this.triggerEvent("updated", { guideCard: payload.guide_card });
          }
        },
        onTimeout: () => {
          this.setData({
            noticeMessage: "后台仍在生成防剧透启发式讲题卡，请稍候重新打开查看最新状态。"
          });
        }
      });
    },

    onFieldInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const field = String(event.currentTarget.dataset.field || "");
      const value = event.detail?.value || "";
      if (!field) {
        return;
      }
      const patch: Record<string, unknown> = {
        [field]: value,
        errorMessage: "",
        noticeMessage: ""
      };
      if (field === "formStep1") {
        patch.step1Length = value.length;
        patch.step1Error = "";
      } else if (field === "formStep2") {
        patch.step2Length = value.length;
        patch.step2Error = "";
      } else if (field === "formStep3") {
        patch.step3Length = value.length;
        patch.step3Error = "";
      } else if (field === "formFoldedAnswer") {
        patch.answerLength = value.length;
        patch.answerError = "";
      }
      this.setData(patch);
    },

    onToggleAnswerExpanded() {
      this.setData({ answerExpanded: !this.data.answerExpanded });
    },

    async onGenerateGuideCard() {
      const item = this.currentMistake();
      const studentId = this.properties.studentId;
      if (!item || !studentId || this.data.busy) {
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
        task: () => ApiClient.generateStaffMistakeGuideCard(studentId, item.id),
        onSuccess: (payload) => {
          this.applyCardState(payload.guide_card, this.data.mistakeInfo);
          if (this.isCardInFlight(payload.guide_card)) {
            this.setData({ noticeMessage: "已入队异步生成防剧透启发式讲题卡..." });
            this.scheduleCardPoll(studentId, item.id);
          } else if (payload.guide_card?.status === "ai_fallback") {
            this.setData({
              noticeMessage: "AI 触发降级保护，已自动切换标准 3 步引导模板，可直接微调或重试。"
            });
          } else {
            this.setData({
              noticeMessage: payload.guide_card?.cache_hit
                ? "已命中同品牌缓存秒出防剧透启发式讲题卡，请审阅或微调。"
                : "已生成防剧透启发式讲题卡草稿，审阅无误后可随日报或练习卷打包放行。"
            });
          }
          this.triggerEvent("updated", { guideCard: payload.guide_card });
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "触发生成防剧透启发式讲题卡失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    async onSaveGuideCard() {
      const item = this.currentMistake();
      const studentId = this.properties.studentId;
      if (!item || !studentId || !this.data.canEdit || this.data.busy) {
        return;
      }

      const step1 = this.data.formStep1.trim();
      const step2 = this.data.formStep2.trim();
      const step3 = this.data.formStep3.trim();
      const answer = this.data.formFoldedAnswer.trim();

      const step1Error = !step1
        ? "请填写第一步“圈题眼与已知条件”引导文案"
        : step1.length > MAX_STEP_LENGTH
          ? `第一步引导最多 ${MAX_STEP_LENGTH} 字`
          : "";
      const step2Error = !step2
        ? "请填写第二步“提示思路或核心公式”引导文案"
        : step2.length > MAX_STEP_LENGTH
          ? `第二步引导最多 ${MAX_STEP_LENGTH} 字`
          : "";
      const step3Error = !step3
        ? "请填写第三步“同类小检验”题目与引导"
        : step3.length > MAX_STEP_LENGTH
          ? `第三步引导最多 ${MAX_STEP_LENGTH} 字`
          : "";
      const answerError = !answer
        ? "请填写折叠参考答案核对要点"
        : answer.length > MAX_ANSWER_LENGTH
          ? `参考答案最多 ${MAX_ANSWER_LENGTH} 字`
          : "";

      if (step1Error || step2Error || step3Error || answerError) {
        this.setData({
          step1Error,
          step2Error,
          step3Error,
          answerError,
          answerExpanded: answerError ? true : this.data.answerExpanded,
          errorMessage: ""
        });
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () =>
          this.setData({
            busy: true,
            step1Error: "",
            step2Error: "",
            step3Error: "",
            answerError: "",
            errorMessage: "",
            noticeMessage: ""
          }),
        task: () =>
          ApiClient.updateStaffMistakeGuideCard(studentId, item.id, {
            step1_focus: step1,
            step2_hint: step2,
            step3_mini_check: step3,
            folded_answer: answer
          }),
        onSuccess: (payload) => {
          this.applyCardState(payload.guide_card, this.data.mistakeInfo);
          this.setData({
            noticeMessage: "已保存三步启发引导与折叠参考答案微调内容。"
          });
          this.triggerEvent("updated", { guideCard: payload.guide_card });
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "保存启发式讲题卡微调失败，请检查内容后重试")
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    async onRetryGuideCard() {
      const item = this.currentMistake();
      const studentId = this.properties.studentId;
      if (!item || !studentId || !this.data.canRetry || this.data.busy) {
        return;
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
        task: () => ApiClient.retryStaffMistakeGuideCard(studentId, item.id),
        onSuccess: (payload) => {
          this.applyCardState(payload.guide_card, this.data.mistakeInfo);
          if (this.isCardInFlight(payload.guide_card)) {
            this.setData({ noticeMessage: "已重新发起异步 AI 生成，请稍候..." });
            this.scheduleCardPoll(studentId, item.id);
          } else if (payload.guide_card?.status === "ai_fallback") {
            this.setData({
              noticeMessage: "本次重试仍触发降级保护，已保留标准 3 步引导模板，可继续微调使用。"
            });
          } else {
            this.setData({
              noticeMessage: "异步重试生成成功，讲题卡已更新为就绪草稿。"
            });
          }
          this.triggerEvent("updated", { guideCard: payload.guide_card });
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "异步重试生成讲题卡失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ busy: false })
      });
    },

    onClose() {
      getComponentAsyncController(this).dispose();
      this.triggerEvent("close");
    }
  }
});
