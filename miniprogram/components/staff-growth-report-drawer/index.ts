import { ApiClient } from "../../services/api";
import {
  GrowthReportItem,
  GrowthReportPeriodType,
  HandwritingSampleItem
} from "../../types/growth-report";
import { getTodayIsoDate } from "../../utils/date";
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
    studentName: {
      type: String,
      value: ""
    }
  },

  data: {
    loading: false,
    busy: false,
    isNonInCare: false,
    isReadonly: false,
    reports: [] as GrowthReportItem[],
    activeReport: null as GrowthReportItem | null,
    handwritingSamples: [] as HandwritingSampleItem[],
    aiSummary: "",
    aiAdvice: "",
    swapPickerVisible: false,
    swapTargetSlot: "early" as "early" | "latest",
    noticeMessage: "",
    errorMessage: ""
  },

  observers: {
    "visible, studentId"(visible: boolean, studentId: number) {
      if (visible && studentId > 0) {
        this.setData({ noticeMessage: "", errorMessage: "", swapPickerVisible: false });
        this.loadReports(studentId);
      } else if (!visible) {
        this.clearPollTimer();
        getComponentRequestGuard(this).invalidate();
      }
    }
  },

  lifetimes: {
    detached() {
      this.clearPollTimer();
      getComponentRequestGuard(this).invalidate();
    }
  },

  methods: {
    clearPollTimer() {
      const self = this as unknown as { _pollTimer?: number };
      if (self._pollTimer) {
        clearTimeout(self._pollTimer);
        self._pollTimer = undefined;
      }
    },

    schedulePoll(reportId: number, attempt = 0) {
      this.clearPollTimer();
      if (!this.properties.visible || attempt >= 12) {
        return;
      }
      const studentId = this.properties.studentId;
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      const self = this as unknown as { _pollTimer?: number };
      self._pollTimer = setTimeout(async () => {
        if (!guard.isCurrent(token) || !this.properties.visible || this.properties.studentId !== studentId) {
          return;
        }
        try {
          const detail = await ApiClient.fetchStaffGrowthReport(studentId, reportId);
          if (!guard.isCurrent(token) || !this.properties.visible || this.properties.studentId !== studentId) {
            return;
          }
          this.applyActiveReport(
            detail.growth_report,
            detail.handwriting_samples,
            detail.student.lifecycle_status
          );
          if (detail.growth_report.status === "ai_generating") {
            this.schedulePoll(reportId, attempt + 1);
          }
        } catch (_err) {
          // Ignore transient poll errors; user can tap manual actions
        }
      }, 1500) as unknown as number;
    },

    async loadReports(studentId?: number, preferredReportId = 0) {
      const targetStudentId = studentId ?? this.properties.studentId;
      if (!targetStudentId) {
        return;
      }
      this.clearPollTimer();
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ loading: true, errorMessage: "" });
      try {
        const payload = await ApiClient.fetchStaffGrowthReports(targetStudentId);
        if (!guard.isCurrent(token) || !this.properties.visible || this.properties.studentId !== targetStudentId) {
          return;
        }
        const list = payload.growth_reports || [];
        const chosen = list.find((r) => r.id === preferredReportId) || list[0] || null;
        this.setData({
          reports: list,
          handwritingSamples: payload.handwriting_samples || [],
          isNonInCare: payload.student.lifecycle_status !== "in_care"
        });
        if (chosen) {
          this.applyActiveReport(chosen, payload.handwriting_samples || [], payload.student.lifecycle_status);
        } else {
          this.setData({ activeReport: null, aiSummary: "", aiAdvice: "", isReadonly: false });
        }
      } catch (error) {
        if (!guard.isCurrent(token) || this.properties.studentId !== targetStudentId) {
          return;
        }
        this.setData({ errorMessage: formatApiError(error, "加载学员成长报告失败") });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    applyActiveReport(
      report: GrowthReportItem,
      samples: HandwritingSampleItem[],
      lifecycleStatus?: string,
      options?: { preserveText?: boolean }
    ) {
      const nonInCare = lifecycleStatus ? lifecycleStatus !== "in_care" : this.data.isNonInCare;
      const isReadonly = report.status === "sent" || nonInCare;
      const nextReports = this.data.reports.some((r) => r.id === report.id)
        ? this.data.reports.map((r) => (r.id === report.id ? report : r))
        : [report, ...this.data.reports];
      const nextData: Record<string, unknown> = {
        reports: nextReports,
        activeReport: report,
        handwritingSamples: samples,
        isNonInCare: nonInCare,
        isReadonly
      };
      if (!options?.preserveText) {
        nextData.aiSummary = report.ai_summary || "";
        nextData.aiAdvice = report.ai_advice || "";
      }
      this.setData(nextData);
      if (report.status === "ai_generating") {
        this.schedulePoll(report.id, 0);
      }
    },

    onSelectReport(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const target = this.data.reports.find((r) => r.id === id);
      if (!target) {
        return;
      }
      this.clearPollTimer();
      getComponentRequestGuard(this).invalidate();
      this.setData({ swapPickerVisible: false, noticeMessage: "", errorMessage: "" });
      this.applyActiveReport(target, this.data.handwritingSamples);
    },

    async onGeneratePeriodDraft(event: WechatMiniprogram.BaseEvent) {
      const periodType = String(event.currentTarget.dataset.period || "weekly") as GrowthReportPeriodType;
      const studentId = this.properties.studentId;
      if (!studentId || this.data.busy || this.data.isNonInCare) {
        return;
      }
      this.clearPollTimer();
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.createStaffGrowthReport(studentId, {
          period_type: periodType,
          reference_date: getTodayIsoDate()
        });
        if (!guard.isCurrent(token) || !this.properties.visible || this.properties.studentId !== studentId) {
          return;
        }
        this.applyActiveReport(res.growth_report, res.handwriting_samples, res.student.lifecycle_status);
        this.setData({
          noticeMessage:
            res.growth_report.status === "ready_for_review"
              ? `已生成${res.growth_report.period_label}草稿，请核对书写对比样本与评语后人工确认发送。`
              : res.growth_report.ai_fallback_message || "正在汇总成长报告评语..."
        });
      } catch (error) {
        if (!guard.isCurrent(token) || this.properties.studentId !== studentId) {
          return;
        }
        this.setData({ errorMessage: formatApiError(error, "生成成长报告草稿失败") });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ busy: false });
        }
      }
    },

    async onRetryAi() {
      const rep = this.data.activeReport;
      const studentId = this.properties.studentId;
      if (!rep || !studentId || this.data.busy || this.data.isReadonly) {
        return;
      }
      this.clearPollTimer();
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.retryStaffGrowthReport(studentId, rep.id);
        if (!guard.isCurrent(token) || !this.properties.visible || this.properties.studentId !== studentId) {
          return;
        }
        this.applyActiveReport(res.growth_report, res.handwriting_samples, res.student.lifecycle_status);
        this.setData({ noticeMessage: "已重新生成成长报告评语草稿。" });
      } catch (error) {
        if (!guard.isCurrent(token) || this.properties.studentId !== studentId) {
          return;
        }
        this.setData({ errorMessage: formatApiError(error, "重试 AI 总结失败") });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ busy: false });
        }
      }
    },

    async onApplyTemplate() {
      const rep = this.data.activeReport;
      const studentId = this.properties.studentId;
      if (!rep || !studentId || this.data.busy || this.data.isReadonly) {
        return;
      }
      this.clearPollTimer();
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.applyStaffGrowthReportTemplate(studentId, rep.id);
        if (!guard.isCurrent(token) || !this.properties.visible || this.properties.studentId !== studentId) {
          return;
        }
        this.applyActiveReport(res.growth_report, res.handwriting_samples, res.student.lifecycle_status);
        this.setData({ noticeMessage: "已填入标准阶段成长评语模板，可微调后发送。" });
      } catch (error) {
        if (!guard.isCurrent(token) || this.properties.studentId !== studentId) {
          return;
        }
        this.setData({ errorMessage: formatApiError(error, "填入标准模板失败") });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ busy: false });
        }
      }
    },

    onToggleSwapPicker() {
      if (this.data.isReadonly) {
        return;
      }
      this.setData({ swapPickerVisible: !this.data.swapPickerVisible });
    },

    onPickSwapSlot(event: WechatMiniprogram.BaseEvent) {
      const slot = String(event.currentTarget.dataset.slot || "early") as "early" | "latest";
      this.setData({ swapTargetSlot: slot });
    },

    async onChooseHandwritingSample(event: WechatMiniprogram.BaseEvent) {
      const photoId = Number(event.currentTarget.dataset.photoId || 0);
      const rep = this.data.activeReport;
      const studentId = this.properties.studentId;
      if (!photoId || !rep || !studentId || this.data.busy || this.data.isReadonly) {
        return;
      }

      const oppositePhotoId =
        this.data.swapTargetSlot === "early"
          ? rep.latest_handwriting?.photo_id
          : rep.early_handwriting?.photo_id;
      if (oppositePhotoId && oppositePhotoId === photoId) {
        this.setData({
          errorMessage: "该张书写样本已在另一侧展示，请选择其他日期的样本进行前后对比"
        });
        return;
      }

      const targetSlot = this.data.swapTargetSlot;
      const payload =
        targetSlot === "early"
          ? { early_handwriting_photo_id: photoId }
          : { latest_handwriting_photo_id: photoId };

      this.clearPollTimer();
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.updateStaffGrowthReport(studentId, rep.id, payload);
        if (!guard.isCurrent(token) || !this.properties.visible || this.properties.studentId !== studentId) {
          return;
        }
        // Preserve any unsaved manual edits in the summary/advice textareas
        this.applyActiveReport(
          res.growth_report,
          res.handwriting_samples,
          res.student.lifecycle_status,
          { preserveText: true }
        );
        this.setData({
          swapPickerVisible: false,
          noticeMessage:
            targetSlot === "early"
              ? "已更新左侧“入托初期基准”书写样本照片。"
              : "已更新右侧“最新工整样本”书写样本照片。"
        });
      } catch (error) {
        if (!guard.isCurrent(token) || this.properties.studentId !== studentId) {
          return;
        }
        this.setData({ errorMessage: formatApiError(error, "替换书写样本失败") });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ busy: false });
        }
      }
    },

    onTextInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const field = String(event.currentTarget.dataset.field || "");
      if (!field) {
        return;
      }
      this.setData({ [field]: event.detail?.value || "", errorMessage: "" });
    },

    async onConfirmSend() {
      const rep = this.data.activeReport;
      const studentId = this.properties.studentId;
      if (!rep || !studentId || this.data.busy || this.data.isReadonly) {
        return;
      }
      const summary = this.data.aiSummary.trim();
      const advice = this.data.aiAdvice.trim();
      if (!summary) {
        this.setData({ errorMessage: "发送前请先完善阶段成长总结评语" });
        return;
      }

      this.clearPollTimer();
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.confirmSendStaffGrowthReport(studentId, rep.id, {
          ai_summary: summary,
          ai_advice: advice
        });
        if (!guard.isCurrent(token) || !this.properties.visible || this.properties.studentId !== studentId) {
          return;
        }
        this.applyActiveReport(res.growth_report, res.handwriting_samples, res.student.lifecycle_status);
        this.setData({
          noticeMessage: "成长报告已人工确认发送！微信服务号模板消息已推往全体已绑定家长。"
        });
        this.triggerEvent("updated");
      } catch (error) {
        if (!guard.isCurrent(token) || this.properties.studentId !== studentId) {
          return;
        }
        this.setData({ errorMessage: formatApiError(error, "确认发送成长报告失败") });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ busy: false });
        }
      }
    },

    onPreviewSamples(event: WechatMiniprogram.BaseEvent) {
      const current = String(event.currentTarget.dataset.url || "");
      const rep = this.data.activeReport;
      const urls = [rep?.early_handwriting?.signed_url, rep?.latest_handwriting?.signed_url].filter(
        (u): u is string => Boolean(u)
      );
      if (!current || urls.length === 0) {
        return;
      }
      wx.previewImage({ current, urls });
    },

    onClose() {
      this.clearPollTimer();
      getComponentRequestGuard(this).invalidate();
      this.triggerEvent("close");
    },

    onStopPropagation() {
      // Prevent modal taps from closing backdrop
    }
  }
});
