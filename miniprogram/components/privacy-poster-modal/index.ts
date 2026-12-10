import { ApiClient } from "../../services/api";
import {
  ProgressPosterPayload,
  ProgressPosterTheme
} from "../../types/acquisition";
import { buildTrialPassReferralSharePayload } from "../../types/share";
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

    exportPosterImage(): Promise<string> {
      return new Promise((resolve, reject) => {
        const query = this.createSelectorQuery();
        query
          .select("#privacy-poster-canvas")
          .fields({ node: true })
          .exec((res) => {
            const canvasNode = res?.[0]?.node;
            if (!canvasNode) {
              reject(new Error("海报画布尚未就绪，请稍候重试"));
              return;
            }
            // Omit x/y/width/height so Canvas 2D exports the entire DPR-scaled buffer cleanly
            // without cropping the top-left quadrant on 2x/3x screens.
            wx.canvasToTempFilePath({
              canvas: canvasNode,
              destWidth: POSTER_WIDTH * 2,
              destHeight: POSTER_HEIGHT * 2,
              fileType: "png",
              success: (fileRes) => resolve(fileRes.tempFilePath),
              fail: () => reject(new Error("导出海报图片失败，请稍后重试"))
            });
          });
      });
    },

    async onSaveToAlbum() {
      if (this.data.saving || this.data.sharing || !this.data.canvasReady) {
        return;
      }
      this.setData({ saving: true, errorMessage: "", noticeMessage: "" });
      try {
        const tempFilePath = await this.exportPosterImage();
        wx.saveImageToPhotosAlbum({
          filePath: tempFilePath,
          success: () => {
            this.setData({
              saving: false,
              noticeMessage: "高清隐私脱敏进步海报已保存至系统相册，可随时留存或分享给亲友。"
            });
            wx.showToast({ title: "已保存至系统相册", icon: "none" });
          },
          fail: (saveErr) => {
            this.setData({ saving: false });
            const errMsg = String(saveErr?.errMsg || "");
            if (errMsg.includes("auth deny") || errMsg.includes("authorize")) {
              wx.showModal({
                title: "需要相册写入权限",
                content: "请在小程序设置中允许「保存到相册」权限，以便保存高清进步海报。",
                confirmText: "去开启",
                confirmColor: "#146C54",
                success: (modalRes) => {
                  if (modalRes.confirm) {
                    wx.openSetting({});
                  }
                }
              });
            } else if (!errMsg.includes("cancel")) {
              this.setData({ errorMessage: "保存到相册失败，请稍后重试" });
            }
          }
        });
      } catch (error) {
        this.setData({
          saving: false,
          errorMessage: error instanceof Error ? error.message : "导出海报图片失败，请稍后重试"
        });
      }
    },

    async onSharePosterCard() {
      const poster = this.data.poster;
      if (!poster?.share_card || this.data.sharing || this.data.saving || !this.data.canvasReady) {
        return;
      }
      this.setData({ sharing: true, errorMessage: "", noticeMessage: "" });
      try {
        const tempFilePath = await this.exportPosterImage();
        // Prefer WeChat's native single-tap image share sheet when available on client version.
        if (typeof wx.showShareImageMenu === "function") {
          wx.showShareImageMenu({
            path: tempFilePath,
            success: () => {
              this.setData({ sharing: false });
            },
            fail: () => {
              this.setData({ sharing: false });
              this.triggerEvent("close");
              this.triggerEvent("openshare", {
                payload: buildTrialPassReferralSharePayload(poster.share_card, tempFilePath)
              });
            }
          });
          return;
        }
        this.setData({ sharing: false });
        this.triggerEvent("close");
        this.triggerEvent("openshare", {
          payload: buildTrialPassReferralSharePayload(poster.share_card, tempFilePath)
        });
      } catch {
        this.setData({ sharing: false });
        this.triggerEvent("close");
        this.triggerEvent("openshare", {
          payload: buildTrialPassReferralSharePayload(poster.share_card)
        });
      }
    },

    onClose() {
      this.triggerEvent("close");
    },

    onStopPropagation() {
      // Keep backdrop tap from firing when interacting with modal content
    }
  }
});
