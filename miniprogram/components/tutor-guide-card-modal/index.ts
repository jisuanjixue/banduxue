import { ApiClient } from "../../services/api";
import { GuideCardModalTarget, MistakeGuideCardItem } from "../../types/mistake";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

const MAX_STEP_LENGTH = 500;
const MAX_ANSWER_LENGTH = 600;

type GuideCardFieldKey = "formStep1" | "formStep2" | "formStep3" | "formFoldedAnswer";

interface FieldConfig {
  field: GuideCardFieldKey;
  lengthKey: "step1Length" | "step2Length" | "step3Length" | "answerLength";
  errorKey: "step1Error" | "step2Error" | "step3Error" | "answerError";
  cardKey: "step1_focus" | "step2_hint" | "step3_mini_check" | "folded_answer";
  maxLength: number;
  emptyMessage: string;
  tooLongMessage: string;
}

// Declarative metadata for the 4 editable Socratic guide card fields to eliminate
// repetitive input, length-counter, validation, and reset boilerplate.
const FIELD_CONFIGS: readonly FieldConfig[] = [
  {
    field: "formStep1",
    lengthKey: "step1Length",
    errorKey: "step1Error",
    cardKey: "step1_focus",
    maxLength: MAX_STEP_LENGTH,
    emptyMessage: "请填写第一步“圈题眼与已知条件”引导文案",
    tooLongMessage: `第一步引导最多 ${MAX_STEP_LENGTH} 字`
  },
  {
    field: "formStep2",
    lengthKey: "step2Length",
    errorKey: "step2Error",
    cardKey: "step2_hint",
    maxLength: MAX_STEP_LENGTH,
    emptyMessage: "请填写第二步“提示思路或核心公式”引导文案",
    tooLongMessage: `第二步引导最多 ${MAX_STEP_LENGTH} 字`
  },
  {
    field: "formStep3",
    lengthKey: "step3Length",
    errorKey: "step3Error",
    cardKey: "step3_mini_check",
    maxLength: MAX_STEP_LENGTH,
    emptyMessage: "请填写第三步“同类小检验”题目与引导",
    tooLongMessage: `第三步引导最多 ${MAX_STEP_LENGTH} 字`
  },
  {
    field: "formFoldedAnswer",
    lengthKey: "answerLength",
    errorKey: "answerError",
    cardKey: "folded_answer",
    maxLength: MAX_ANSWER_LENGTH,
    emptyMessage: "请填写折叠参考答案核对要点",
    tooLongMessage: `参考答案最多 ${MAX_ANSWER_LENGTH} 字`
  }
];

const FIELD_CONFIG_MAP: Record<string, FieldConfig> = FIELD_CONFIGS.reduce(
  (acc, cfg) => {
    acc[cfg.field] = cfg;
    return acc;
  },
  {} as Record<string, FieldConfig>
);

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
    mistakeInfo: null as GuideCardModalTarget | null,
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
        this.resetModalState();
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
    currentMistake(): GuideCardModalTarget | null {
      const raw = this.properties.mistake as unknown as GuideCardModalTarget | null | undefined;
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

    buildCardStatePatch(
      card: MistakeGuideCardItem | null,
      mistakeInfo?: GuideCardModalTarget | null,
      isLoading = false
    ): Record<string, unknown> {
      const inFlight = this.isCardInFlight(card);
      const canEdit = Boolean(card && (card.can_edit ?? (card.status === "draft" || card.status === "ai_fallback")));
      // Only `ai_fallback` cards may be retried so ready drafts are never downgraded.
      const canRetry = Boolean(card && card.status === "ai_fallback" && (card.can_retry ?? true));
      const patch: Record<string, unknown> = {
        guideCard: card,
        isInFlight: inFlight,
        canEdit,
        canRetry,
        showFooter: !isLoading && !inFlight && (!card || canEdit)
      };

      for (const cfg of FIELD_CONFIGS) {
        const text = card ? card[cfg.cardKey] || "" : "";
        patch[cfg.field] = text;
        patch[cfg.lengthKey] = text.length;
        patch[cfg.errorKey] = "";
      }

      if (mistakeInfo !== undefined) {
        patch.mistakeInfo = mistakeInfo;
      }
      return patch;
    },

    applyCardState(
      card: MistakeGuideCardItem | null,
      mistakeInfo?: GuideCardModalTarget | null,
      isLoading = false
    ) {
      this.setData(this.buildCardStatePatch(card, mistakeInfo, isLoading));
    },

    resetModalState() {
      this.setData({
        ...this.buildCardStatePatch(null, null, false),
        loading: false,
        busy: false,
        subtitleText: "",
        showFooter: false,
        answerExpanded: false,
        noticeMessage: "",
        errorMessage: ""
      });
    },

    async openAndLoad() {
      const item = this.currentMistake();
      const studentId = this.properties.studentId;
      if (!item || !studentId) {
        this.resetModalState();
        return;
      }

      const subtitle = this.properties.studentName
        ? `${this.properties.studentName} · ${item.subject}错题引导`
        : `${item.subject}错题引导`;

      // Immediately hydrate or clear `guideCard`, form fields, and field errors even when
      // `item.guide_card` is null so Mistake A's card can never flash or linger under Mistake B.
      const initialCard = item.guide_card || null;
      const initialLoading = !initialCard;
      this.setData({
        ...this.buildCardStatePatch(initialCard, item, initialLoading),
        loading: initialLoading,
        busy: false,
        subtitleText: subtitle,
        answerExpanded: false,
        noticeMessage: "",
        errorMessage: ""
      });

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ loading: initialLoading, errorMessage: "" }),
        task: () => ApiClient.fetchStaffMistakeGuideCard(studentId, item.id),
        onSuccess: (payload) => {
          this.applyCardState(payload.guide_card, payload.mistake || item, false);
          if (this.isCardInFlight(payload.guide_card)) {
            this.scheduleCardPoll(studentId, item.id);
          }
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "读取防剧透启发式讲题卡失败，请稍后重试")
          });
        },
        onFinally: () => {
          const card = this.data.guideCard;
          const inFlight = this.isCardInFlight(card);
          this.setData({
            loading: false,
            showFooter: !inFlight && (!card || this.data.canEdit)
          });
        }
      });
    },

    scheduleCardPoll(studentId: number, mistakeId: number) {
      getComponentAsyncController(this).poll({
        getContextKey: () => this.contextKey(),
        tick: () => ApiClient.fetchStaffMistakeGuideCard(studentId, mistakeId),
        shouldContinue: (payload) => this.isCardInFlight(payload.guide_card),
        onTick: (payload) => {
          this.applyCardState(payload.guide_card, payload.mistake || this.data.mistakeInfo, false);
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
      const config = FIELD_CONFIG_MAP[field];
      if (!config) {
        return;
      }
      const value = event.detail?.value || "";
      this.setData({
        [config.field]: value,
        [config.lengthKey]: value.length,
        [config.errorKey]: "",
        errorMessage: "",
        noticeMessage: ""
      });
    },

    onToggleAnswerExpanded() {
      this.setData({ answerExpanded: !this.data.answerExpanded });
    },

    onGenerateGuideCard() {
      this.runCardGeneration("generate");
    },

    onRetryGuideCard() {
      if (!this.data.canRetry) {
        return;
      }
      this.runCardGeneration("retry");
    },

    async runCardGeneration(mode: "generate" | "retry") {
      const item = this.currentMistake();
      const studentId = this.properties.studentId;
      if (!item || !studentId || this.data.busy) {
        return;
      }

      const isRetry = mode === "retry";
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ busy: true, errorMessage: "", noticeMessage: "" }),
        task: () =>
          isRetry
            ? ApiClient.retryStaffMistakeGuideCard(studentId, item.id)
            : ApiClient.generateStaffMistakeGuideCard(studentId, item.id),
        onSuccess: (payload) => {
          const card = payload.guide_card;
          this.applyCardState(card, this.data.mistakeInfo, false);
          if (this.isCardInFlight(card)) {
            this.setData({
              noticeMessage: isRetry
                ? "已重新发起异步 AI 生成，请稍候..."
                : "已入队异步生成防剧透启发式讲题卡..."
            });
            this.scheduleCardPoll(studentId, item.id);
          } else if (card?.status === "ai_fallback") {
            this.setData({
              noticeMessage: isRetry
                ? "本次重试仍触发降级保护，已保留标准 3 步引导模板，可继续微调使用。"
                : "AI 触发降级保护，已自动切换标准 3 步引导模板，可直接微调或重试。"
            });
          } else {
            this.setData({
              noticeMessage: isRetry
                ? "异步重试生成成功，讲题卡已更新为就绪草稿。"
                : card?.cache_hit
                  ? "已命中同品牌缓存秒出防剧透启发式讲题卡，请审阅或微调。"
                  : "已生成防剧透启发式讲题卡草稿，审阅无误后可随日报或练习卷打包放行。"
            });
          }
          this.triggerEvent("updated", { guideCard: card });
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(
              error,
              isRetry
                ? "异步重试生成讲题卡失败，请稍后重试"
                : "触发生成防剧透启发式讲题卡失败，请稍后重试"
            )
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

      const trimmedValues: Record<string, string> = {};
      const errorPatch: Record<string, string> = {};
      let hasError = false;

      for (const cfg of FIELD_CONFIGS) {
        const raw = String((this.data as Record<string, unknown>)[cfg.field] || "").trim();
        trimmedValues[cfg.cardKey] = raw;
        const err = !raw ? cfg.emptyMessage : raw.length > cfg.maxLength ? cfg.tooLongMessage : "";
        errorPatch[cfg.errorKey] = err;
        if (err) {
          hasError = true;
        }
      }

      if (hasError) {
        this.setData({
          ...errorPatch,
          answerExpanded: errorPatch.answerError ? true : this.data.answerExpanded,
          errorMessage: ""
        });
        return;
      }

      const clearedErrors: Record<string, string> = {};
      for (const cfg of FIELD_CONFIGS) {
        clearedErrors[cfg.errorKey] = "";
      }

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () =>
          this.setData({
            ...clearedErrors,
            busy: true,
            errorMessage: "",
            noticeMessage: ""
          }),
        task: () =>
          ApiClient.updateStaffMistakeGuideCard(studentId, item.id, {
            step1_focus: trimmedValues.step1_focus,
            step2_hint: trimmedValues.step2_hint,
            step3_mini_check: trimmedValues.step3_mini_check,
            folded_answer: trimmedValues.folded_answer
          }),
        onSuccess: (payload) => {
          this.applyCardState(payload.guide_card, this.data.mistakeInfo, false);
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

    onClose() {
      getComponentAsyncController(this).dispose();
      this.resetModalState();
      this.triggerEvent("close");
    }
  }
});
