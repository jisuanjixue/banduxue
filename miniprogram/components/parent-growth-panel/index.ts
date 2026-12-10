import { ApiClient } from "../../services/api";
import { ReadonlyExpiredNotice } from "../../types/daily-report";
import { BadgeWallItem, HabitPointLedgerItem } from "../../types/incentive";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";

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
    balance: 0,
    totalEarned: 0,
    badges: [] as BadgeWallItem[],
    ledgers: [] as HabitPointLedgerItem[],
    readonlyExpiredNotice: null as ReadonlyExpiredNotice | null
  },

  observers: {
    "studentId, refreshNonce"(studentId: number) {
      if (studentId > 0) {
        this.loadHabitPoints(studentId);
      }
    }
  },

  lifetimes: {
    detached() {
      getComponentRequestGuard(this).invalidate();
    }
  },

  methods: {
    async loadHabitPoints(studentId: number) {
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ loading: true, errorMessage: "" });
      try {
        const payload = await ApiClient.fetchParentStudentHabitPoints(studentId);
        if (!guard.isCurrent(token) || this.properties.studentId !== studentId) {
          return;
        }
        this.setData({
          studentNickname: payload.student.nickname,
          studentGrade: payload.student.grade,
          balance: payload.balance,
          totalEarned: payload.total_earned,
          badges: payload.badges || [],
          ledgers: payload.ledgers || [],
          readonlyExpiredNotice: payload.readonly_expired_notice || null
        });
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载习惯积分与荣誉勋章失败，请稍后重试")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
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
