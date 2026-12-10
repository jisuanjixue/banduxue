import { ApiClient } from "../../services/api";
import { ReadonlyExpiredNotice } from "../../types/daily-report";
import { GrowthReportItem } from "../../types/growth-report";
import { BadgeWallItem, HabitPointLedgerItem } from "../../types/incentive";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";

interface DurationBarPoint {
  dateLabel: string;
  minutes: number;
  widthPercent: number;
}

function buildDurationBars(report: GrowthReportItem | null): DurationBarPoint[] {
  const series = report?.stats_snapshot?.daily_duration_series || [];
  if (series.length === 0) {
    return [];
  }
  const maxMinutes = Math.max(
    1,
    ...series.map((point) => Number(point.minutes || 0))
  );
  // Display the most recent up to 7 active days for clean visual comparison
  const recent = series.slice(-7);
  return recent.map((point) => {
    const minutes = Number(point.minutes || 0);
    return {
      dateLabel: point.date.slice(5),
      minutes,
      widthPercent: Math.max(12, Math.round((minutes / maxMinutes) * 100))
    };
  });
}

Component({
  properties: {
    studentId: {
      type: Number,
      value: 0
    },
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    loading: false,
    errorMessage: "",
    studentNickname: "",
    studentGrade: 0,
    growthReports: [] as GrowthReportItem[],
    activeGrowthReport: null as GrowthReportItem | null,
    durationBars: [] as DurationBarPoint[],
    balance: 0,
    totalEarned: 0,
    badges: [] as BadgeWallItem[],
    hasUnlockedBadge: false,
    ledgers: [] as HabitPointLedgerItem[],
    readonlyExpiredNotice: null as ReadonlyExpiredNotice | null
  },

  observers: {
    "studentId, refreshNonce"(studentId: number) {
      if (studentId > 0) {
        this.loadGrowthData(studentId);
      }
    }
  },

  lifetimes: {
    detached() {
      getComponentRequestGuard(this).invalidate();
    }
  },

  methods: {
    async loadGrowthData(studentId: number) {
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ loading: true, errorMessage: "" });
      try {
        const [reportsPayload, pointsPayload] = await Promise.all([
          ApiClient.fetchParentGrowthReports(studentId),
          ApiClient.fetchParentStudentHabitPoints(studentId)
        ]);
        if (!guard.isCurrent(token) || this.properties.studentId !== studentId) {
          return;
        }
        const reports = reportsPayload.growth_reports || [];
        const previousId = this.data.activeGrowthReport?.id || 0;
        const active = reports.find((item) => item.id === previousId) || reports[0] || null;
        this.setData({
          studentNickname: pointsPayload.student.nickname || reportsPayload.student.nickname,
          studentGrade: pointsPayload.student.grade || reportsPayload.student.grade,
          growthReports: reports,
          activeGrowthReport: active,
          durationBars: buildDurationBars(active),
          balance: pointsPayload.balance,
          totalEarned: pointsPayload.total_earned,
          badges: pointsPayload.badges || [],
          hasUnlockedBadge: (pointsPayload.badges || []).some((b) => b.unlocked),
          ledgers: pointsPayload.ledgers || [],
          readonlyExpiredNotice:
            pointsPayload.readonly_expired_notice || reportsPayload.readonly_expired_notice || null
        });
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载成长报告与习惯积分失败，请稍后重试")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    onSelectGrowthReport(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const found = this.data.growthReports.find((item) => item.id === id);
      if (!found) {
        return;
      }
      this.setData({
        activeGrowthReport: found,
        durationBars: buildDurationBars(found)
      });
    },

    onPreviewHandwritingSamples(event: WechatMiniprogram.TouchEvent) {
      const report = this.data.activeGrowthReport;
      if (!report) {
        return;
      }
      const urls = [report.early_handwriting?.signed_url, report.latest_handwriting?.signed_url].filter(
        (url): url is string => Boolean(url)
      );
      if (urls.length === 0) {
        return;
      }
      const current = String(event.currentTarget.dataset.url || "") || urls[0];
      wx.previewImage({ current, urls });
    },

    onGeneratePoster() {
      const report = this.data.activeGrowthReport;
      this.triggerEvent("openposter", {
        theme: "growth_report",
        growthReportId: report ? report.id : 0
      });
    },

    onGenerateBadgePoster() {
      const latestUnlocked = [...this.data.badges]
        .reverse()
        .find((b) => b.unlocked && b.student_badge_id);
      this.triggerEvent("openposter", {
        theme: "badge",
        studentBadgeId: latestUnlocked?.student_badge_id || 0
      });
    },

    onCallCampus() {
      const phone = this.data.readonlyExpiredNotice?.contact_phone;
      if (!phone) {
        return;
      }
      wx.makePhoneCall({ phoneNumber: phone });
    }
  }
});
