import { ApiClient } from "../../services/api";
import { HabitPointLedgerItem } from "../../types/incentive";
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
    submitting: false,
    balance: 0,
    totalEarned: 0,
    ledgers: [] as HabitPointLedgerItem[],
    rewardName: "",
    pointsInput: "",
    overBalanceWarning: "",
    rewardError: "",
    pointsError: "",
    noticeMessage: "",
    errorMessage: ""
  },

  observers: {
    "visible, studentId"(visible: boolean, studentId: number) {
      if (visible && studentId > 0) {
        this.setData({
          rewardName: "",
          pointsInput: "",
          overBalanceWarning: "",
          rewardError: "",
          pointsError: "",
          noticeMessage: "",
          errorMessage: ""
        });
        this.loadPointsSummary(studentId);
      } else if (!visible) {
        getComponentRequestGuard(this).invalidate();
      }
    }
  },

  lifetimes: {
    detached() {
      getComponentRequestGuard(this).invalidate();
    }
  },

  methods: {
    async loadPointsSummary(studentId: number) {
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ loading: true, errorMessage: "" });
      try {
        const payload = await ApiClient.fetchStaffStudentHabitPoints(studentId);
        if (!guard.isCurrent(token) || !this.properties.visible) {
          return;
        }
        this.setData({
          balance: payload.balance,
          totalEarned: payload.total_earned,
          ledgers: (payload.ledgers || []).slice(0, 6)
        });
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载学员习惯积分余额失败")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    onRewardInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.setData({
        rewardName: event.detail?.value || "",
        rewardError: "",
        errorMessage: ""
      });
    },

    onPointsInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const raw = (event.detail?.value || "").trim();
      const parsed = Number(raw);
      const overBalanceWarning =
        raw.length > 0 && Number.isInteger(parsed) && parsed > this.data.balance
          ? `扣减分值（${parsed} 分）超出当前可用余额（${this.data.balance} 分），将无法提交核销`
          : "";
      this.setData({
        pointsInput: raw,
        overBalanceWarning,
        pointsError: "",
        errorMessage: ""
      });
    },

    async onConfirmRedeem() {
      const studentId = this.properties.studentId;
      if (!studentId || this.data.submitting) {
        return;
      }

      const rewardName = this.data.rewardName.trim();
      const parsedPoints = Number(this.data.pointsInput.trim());
      const rewardError = rewardName ? "" : "请填写线下兑换实物奖品名称";
      let pointsError = "";
      if (!Number.isInteger(parsedPoints) || parsedPoints <= 0) {
        pointsError = "请填写大于 0 的整数扣减分值";
      } else if (parsedPoints > this.data.balance) {
        pointsError = `当前可用余额仅剩 ${this.data.balance} 分，不可超额核销`;
      }

      if (rewardError || pointsError) {
        this.setData({ rewardError, pointsError });
        return;
      }

      this.setData({ submitting: true, rewardError: "", pointsError: "", errorMessage: "", noticeMessage: "" });
      try {
        const res = await ApiClient.redeemStaffStudentHabitPoints(studentId, {
          points: parsedPoints,
          reward_name: rewardName
        });
        this.setData({
          balance: res.balance,
          totalEarned: res.total_earned,
          ledgers: (res.ledgers || []).slice(0, 6),
          rewardName: "",
          pointsInput: "",
          overBalanceWarning: "",
          noticeMessage: `核销成功！已扣减 ${parsedPoints} 分，当前剩余可用习惯积分 ${res.balance} 分。`
        });
        this.triggerEvent("redeemed", { studentId, balance: res.balance });
      } catch (error) {
        this.setData({
          errorMessage: formatApiError(error, "线下兑奖核销失败，请稍后重试")
        });
      } finally {
        this.setData({ submitting: false });
      }
    },

    onClose() {
      this.triggerEvent("close");
    },

    onStopPropagation() {
      // Keep taps inside modal from dismissing backdrop
    }
  }
});
