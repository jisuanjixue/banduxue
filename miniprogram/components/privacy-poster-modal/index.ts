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
    canvasReady: false,
    poster: null as ProgressPosterPayload | null,
    noticeMessage: "",
    errorMessage: ""
  },

  lifetimes: {
    detached() {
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
          getComponentAsyncController(this).dispose();
          this.setData({ canvasReady: false, errorMessage: "", noticeMessage: "" });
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
    contextKey(): string {
      return `poster:${this.properties.studentId}:${this.data.activeTheme}:${this.properties.visible ? 1 : 0}`;
    },

    onSwitchTheme(event: WechatMiniprogram.BaseEvent) {
      const next = String(event.currentTarget.dataset.key || "growth_report") as ProgressPosterTheme;
      if (next === this.data.activeTheme || this.data.loading) {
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

      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () =>
          this.setData({
            loading: true,
            canvasReady: false,
            errorMessage: "",
            noticeMessage: ""
          }),
        task: () => ApiClient.fetchParentProgressPoster(studentId, params),
        onSuccess: async (poster) => {
          this.setData({ poster, rendering: true });
          await this.renderToCanvas(poster);
        },
        onError: (error) => {
          this.setData({
            errorMessage: formatApiError(error, "加载隐私脱敏海报数据失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ loading: false, rendering: false })
      });
    },

    renderToCanvas(poster: ProgressPosterPayload): Promise<void> {
      return new Promise((resolve) => {
        wx.nextTick(() => {
          const query = this.createSelectorQuery();
          query
            .select("#privacy-poster-canvas")
            .fields({ node: true, size: true })
            .exec(async (res) => {
              const node = res?.[0]?.node;
              if (!node || !this.properties.visible) {
                resolve();
                return;
              }
              try {
                await drawPrivacyProgressPoster(node, poster);
                if (this.properties.visible) {
                  this.setData({ canvasReady: true });
                }
              } catch {
                if (this.properties.visible) {
                  this.setData({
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

    onSaveToAlbum() {
      if (this.data.saving || !this.data.canvasReady) {
        return;
      }
      this.setData({ saving: true, errorMessage: "", noticeMessage: "" });

      const query = this.createSelectorQuery();
      query
        .select("#privacy-poster-canvas")
        .fields({ node: true })
        .exec((res) => {
          const canvasNode = res?.[0]?.node;
          if (!canvasNode) {
            this.setData({ saving: false, errorMessage: "海报画布尚未就绪，请稍候重试" });
            return;
          }

          wx.canvasToTempFilePath({
            canvas: canvasNode,
            x: 0,
            y: 0,
            width: POSTER_WIDTH,
            height: POSTER_HEIGHT,
            destWidth: POSTER_WIDTH * 2,
            destHeight: POSTER_HEIGHT * 2,
            fileType: "png",
            success: (fileRes) => {
              wx.saveImageToPhotosAlbum({
                filePath: fileRes.tempFilePath,
                success: () => {
                  this.setData({
                    saving: false,
                    noticeMessage: "高清隐私脱敏进步海报已保存至系统相册，快去发朋友圈分享吧！"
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
            },
            fail: () => {
              this.setData({
                saving: false,
                errorMessage: "导出海报图片失败，请稍后重试"
              });
            }
          });
        });
    },

    onSharePosterCard() {
      const poster = this.data.poster;
      if (!poster?.share_card) {
        return;
      }
      this.triggerEvent("close");
      this.triggerEvent("openshare", {
        payload: buildTrialPassReferralSharePayload(poster.share_card)
      });
    },

    onClose() {
      this.triggerEvent("close");
    },

    onStopPropagation() {
      // Keep backdrop tap from firing when interacting with modal content
    }
  }
});
