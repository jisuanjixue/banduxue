import { wechatDevice } from "../../adapters/wechat-device";
import { ApiClient } from "../../services/api";
import {
  ProgressPosterPayload,
  ProgressPosterTheme
} from "../../types/acquisition";
import { buildTrialPassReferralSharePayload } from "../../types/share";
import { showConfirm, showToast } from "../../utils/feedback";
import {
  drawPrivacyProgressPoster,
  POSTER_HEIGHT,
  POSTER_WIDTH
} from "../../utils/poster-canvas";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

const THEME_TABS: Array<{ key: ProgressPosterTheme; label: string }> = [
  { key: "growth_report", label: "成长对比" },
  { key: "daily_report", label: "今日学情" },
  { key: "badge", label: "荣誉勋章" }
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
    initialTheme: {
      type: String,
      value: "growth_report"
    },
    dailyReportId: {
      type: Number,
      value: 0
    },
    growthReportId: {
      type: Number,
      value: 0
    },
    studentBadgeId: {
      type: Number,
      value: 0
    }
  },

  data: {
    themeTabs: THEME_TABS,
    activeTheme: "growth_report" as ProgressPosterTheme,
    loading: false,
    rendering: false,
    saving: false,
    sharing: false,
    canvasReady: false,
    poster: null as ProgressPosterPayload | null,
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    attached() {
      (this as unknown as { _renderSeq: number })._renderSeq = 0;
    },
    detached() {
      (this as unknown as { _renderSeq: number })._renderSeq =
        ((this as unknown as { _renderSeq: number })._renderSeq || 0) + 1;
      getComponentAsyncController(this).dispose();
    }
  },

  observers: {
    "visible, studentId, initialTheme, dailyReportId, growthReportId, studentBadgeId"(
      visible: boolean,
      studentId: number,
      initialTheme: string
    ) {
      if (!visible || !studentId) {
        if (!visible) {
          this.bumpRenderSeq();
          getComponentAsyncController(this).dispose();
          this.setData({
            loading: false,
            rendering: false,
            canvasReady: false,
            errorMessage: "",
            noticeMessage: ""
          });
        }
        return;
      }

      const nextTheme: ProgressPosterTheme =
        initialTheme === "daily_report" || initialTheme === "badge"
          ? initialTheme
          : "growth_report";
      this.setData({ activeTheme: nextTheme });
      this.loadAndRenderPoster(nextTheme);
    }
  },

  methods: {
    bumpRenderSeq(): number {
      const host = this as unknown as { _renderSeq: number };
      host._renderSeq = (host._renderSeq || 0) + 1;
      return host._renderSeq;
    },

    isRenderCurrent(seq: number): boolean {
      const host = this as unknown as { _renderSeq: number };
      return this.properties.visible && host._renderSeq === seq;
    },

    contextKey(): string {
      return [
        "poster",
        this.properties.studentId,
        this.data.activeTheme,
        this.properties.dailyReportId,
        this.properties.growthReportId,
        this.properties.studentBadgeId,
        this.properties.visible ? 1 : 0
      ].join(":");
    },

    onSwitchTheme(event: WechatMiniprogram.BaseEvent) {
      const next = String(event.currentTarget.dataset.key || "growth_report") as ProgressPosterTheme;
      if (next === this.data.activeTheme || this.data.loading || this.data.rendering) {
        return;
      }
      this.setData({ activeTheme: next });
      this.loadAndRenderPoster(next);
    },

    async loadAndRenderPoster(theme: ProgressPosterTheme) {
      const studentId = this.properties.studentId;
      if (!studentId || !this.properties.visible) {
        return;
      }

      const params: {
        theme: ProgressPosterTheme;
        daily_report_id?: number;
        growth_report_id?: number;
        student_badge_id?: number;
      } = { theme };
      if (theme === "daily_report" && this.properties.dailyReportId > 0) {
        params.daily_report_id = this.properties.dailyReportId;
      } else if (theme === "growth_report" && this.properties.growthReportId > 0) {
        params.growth_report_id = this.properties.growthReportId;
      } else if (theme === "badge" && this.properties.studentBadgeId > 0) {
        params.student_badge_id = this.properties.studentBadgeId;
      }

      const renderSeq = this.bumpRenderSeq();

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () =>
          this.setData({
            loading: true,
            rendering: false,
            canvasReady: false,
            errorMessage: "",
            noticeMessage: ""
          }),
        task: () => ApiClient.fetchParentProgressPoster(studentId, params),
        onSuccess: (poster) => {
          if (!this.isRenderCurrent(renderSeq)) {
            return;
          }
          this.setData({ poster, rendering: true });
          this.renderToCanvas(poster, renderSeq);
        },
        onError: (error) => {
          this.setData({
            rendering: false,
            errorMessage: formatApiError(error, "加载隐私脱敏海报数据失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ loading: false })
      });
    },

    renderToCanvas(poster: ProgressPosterPayload, seq: number): Promise<void> {
      return new Promise((resolve) => {
        wx.nextTick(() => {
          if (!this.isRenderCurrent(seq)) {
            resolve();
            return;
          }
          const query = this.createSelectorQuery();
          query
            .select("#privacy-poster-canvas")
            .fields({ node: true, size: true })
            .exec(async (res) => {
              const node = res?.[0]?.node;
              if (!node || !this.isRenderCurrent(seq)) {
                resolve();
                return;
              }
              try {
                await drawPrivacyProgressPoster(node, poster);
                if (this.isRenderCurrent(seq)) {
                  this.setData({ canvasReady: true, rendering: false });
                }
              } catch {
                if (this.isRenderCurrent(seq)) {
                  this.setData({
                    rendering: false,
                    errorMessage: "海报绘制遇到异常，请点击主题标签重试"
                  });
                }
              } finally {
                resolve();
              }
            });
        });
      });
    },

    async onSaveToAlbum() {
      if (this.data.saving || this.data.sharing || !this.data.canvasReady) {
        return;
      }
      this.setData({ saving: true, errorMessage: "", noticeMessage: "" });

      const exported = await wechatDevice.exportCanvasImage({
        component: this,
        selector: "#privacy-poster-canvas",
        destWidth: POSTER_WIDTH * 2,
        destHeight: POSTER_HEIGHT * 2,
        fileType: "png"
      });
      if (exported.status !== "exported") {
        this.setData({ saving: false, errorMessage: exported.message });
        return;
      }

      const saved = await wechatDevice.saveImageToAlbum(exported.filePath);
      this.setData({ saving: false });

      if (saved.status === "saved") {
        this.setData({
          noticeMessage: "高清隐私脱敏进步海报已保存至系统相册，可随时留存或分享给亲友。"
        });
        showToast("已保存至系统相册");
      } else if (saved.status === "permission_denied") {
        const confirmed = await showConfirm({
          title: "需要相册写入权限",
          content: "请在小程序设置中允许「保存到相册」权限，以便保存高清进步海报。",
          confirmText: "去开启"
        });
        if (confirmed) {
          await wechatDevice.openSettings();
        }
      } else if (saved.status === "failed") {
        this.setData({ errorMessage: saved.message });
      }
    },

    async onSharePosterCard() {
      const poster = this.data.poster;
      if (!poster?.share_card || this.data.sharing || this.data.saving || !this.data.canvasReady) {
        return;
      }
      this.setData({ sharing: true, errorMessage: "", noticeMessage: "" });

      const exported = await wechatDevice.exportCanvasImage({
        component: this,
        selector: "#privacy-poster-canvas",
        destWidth: POSTER_WIDTH * 2,
        destHeight: POSTER_HEIGHT * 2,
        fileType: "png"
      });
      if (exported.status !== "exported") {
        this.setData({ sharing: false });
        this.triggerEvent("close");
        this.triggerEvent("openshare", {
          payload: buildTrialPassReferralSharePayload(poster.share_card)
        });
        return;
      }

      // Prefer WeChat's native single-tap image share sheet; fall back to card share otherwise.
      const shared = await wechatDevice.shareImageFile(exported.filePath);
      this.setData({ sharing: false });
      if (shared.status !== "shared") {
        this.triggerEvent("close");
        this.triggerEvent("openshare", {
          payload: buildTrialPassReferralSharePayload(poster.share_card, exported.filePath)
        });
      }
    },

    onClose() {
      this.triggerEvent("close");
    }
  }
});
