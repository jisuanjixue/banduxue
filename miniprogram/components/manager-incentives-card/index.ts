import { ApiClient } from "../../services/api";
import { HabitPointRuleItem, HonorBadgeItem } from "../../types/incentive";
import { IconName } from "../../types/session";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";

const BADGE_ICON_OPTIONS: Array<{ key: IconName; label: string }> = [
  { key: "award", label: "奖章" },
  { key: "sparkles", label: "星耀" },
  { key: "bookOpen", label: "书卷" },
  { key: "shield", label: "盾徽" },
  { key: "check", label: "达标" },
  { key: "heart", label: "暖心" }
];

Component({
  properties: {
    campusId: {
      type: Number,
      value: 0
    }
  },

  data: {
    loading: false,
    busy: false,
    rules: [] as HabitPointRuleItem[],
    badges: [] as HonorBadgeItem[],
    badgeIconOptions: BADGE_ICON_OPTIONS,
    noticeMessage: "",
    errorMessage: "",
    modalType: "" as "" | "rule" | "badge",
    editingId: 0,
    ruleLabel: "",
    rulePoints: "3",
    badgeName: "",
    badgeIconKey: "award" as IconName,
    badgePoints: "50",
    badgeDesc: "",
    ruleLabelError: "",
    rulePointsError: "",
    badgeNameError: "",
    badgePointsError: "",
    fieldError: ""
  },

  observers: {
    campusId(campusId: number) {
      if (campusId > 0) {
        this.loadConfig(campusId);
      } else {
        this.setData({ rules: [], badges: [] });
      }
    }
  },

  lifetimes: {
    detached() {
      getComponentRequestGuard(this).invalidate();
    }
  },

  methods: {
    async loadConfig(campusId?: number) {
      const targetCampusId = campusId ?? this.properties.campusId;
      if (!targetCampusId) {
        return;
      }
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ loading: true, errorMessage: "" });
      try {
        const [rulesRes, badgesRes] = await Promise.all([
          ApiClient.fetchCampusHabitRules(targetCampusId),
          ApiClient.fetchCampusHonorBadges(targetCampusId)
        ]);
        if (!guard.isCurrent(token) || this.properties.campusId !== targetCampusId) {
          return;
        }
        this.setData({
          rules: rulesRes.habit_point_rules || [],
          badges: badgesRes.honor_badges || []
        });
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载校区习惯积分与荣誉勋章配置失败")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    onOpenCreateRule() {
      this.setData({
        modalType: "rule",
        editingId: 0,
        ruleLabel: "",
        rulePoints: "3",
        ruleLabelError: "",
        rulePointsError: "",
        fieldError: ""
      });
    },

    onOpenEditRule(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.rules.find((r) => r.id === id);
      if (!item) {
        return;
      }
      this.setData({
        modalType: "rule",
        editingId: item.id,
        ruleLabel: item.label,
        rulePoints: String(item.points),
        ruleLabelError: "",
        rulePointsError: "",
        fieldError: ""
      });
    },

    async onToggleRuleActive(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.rules.find((r) => r.id === id);
      if (!item || this.data.busy) {
        return;
      }
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        await ApiClient.updateCampusHabitRule(this.properties.campusId, id, {
          active: !item.active
        });
        await this.loadConfig();
      } catch (error) {
        this.setData({ errorMessage: formatApiError(error, "更新习惯积分标签状态失败") });
      } finally {
        this.setData({ busy: false });
      }
    },

    async onDeleteRule(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      if (!id || this.data.busy) {
        return;
      }
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        await ApiClient.deleteCampusHabitRule(this.properties.campusId, id);
        this.setData({ noticeMessage: "已删除该习惯积分快捷标签。" });
        await this.loadConfig();
      } catch (error) {
        this.setData({ errorMessage: formatApiError(error, "删除习惯积分标签失败") });
      } finally {
        this.setData({ busy: false });
      }
    },

    onOpenCreateBadge() {
      this.setData({
        modalType: "badge",
        editingId: 0,
        badgeName: "",
        badgeIconKey: "award",
        badgePoints: "50",
        badgeDesc: "",
        badgeNameError: "",
        badgePointsError: "",
        fieldError: ""
      });
    },

    onOpenEditBadge(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.badges.find((b) => b.id === id);
      if (!item) {
        return;
      }
      this.setData({
        modalType: "badge",
        editingId: item.id,
        badgeName: item.name,
        badgeIconKey: item.icon_key,
        badgePoints: String(item.required_total_points),
        badgeDesc: item.description,
        badgeNameError: "",
        badgePointsError: "",
        fieldError: ""
      });
    },

    async onToggleBadgeActive(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.badges.find((b) => b.id === id);
      if (!item || this.data.busy) {
        return;
      }
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        await ApiClient.updateCampusHonorBadge(this.properties.campusId, id, {
          active: !item.active
        });
        await this.loadConfig();
      } catch (error) {
        this.setData({ errorMessage: formatApiError(error, "更新荣誉勋章状态失败") });
      } finally {
        this.setData({ busy: false });
      }
    },

    async onDeleteBadge(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      if (!id || this.data.busy) {
        return;
      }
      this.setData({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        await ApiClient.deleteCampusHonorBadge(this.properties.campusId, id);
        this.setData({ noticeMessage: "已删除该荣誉勋章配置（已解锁学员历史荣誉保留）。" });
        await this.loadConfig();
      } catch (error) {
        this.setData({ errorMessage: formatApiError(error, "删除荣誉勋章失败") });
      } finally {
        this.setData({ busy: false });
      }
    },

    onFieldInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const field = String(event.currentTarget.dataset.field || "");
      if (!field) {
        return;
      }
      const patch: Record<string, unknown> = { [field]: event.detail?.value || "", fieldError: "" };
      if (field === "ruleLabel") patch.ruleLabelError = "";
      if (field === "rulePoints") patch.rulePointsError = "";
      if (field === "badgeName") patch.badgeNameError = "";
      if (field === "badgePoints") patch.badgePointsError = "";
      this.setData(patch);
    },

    onPickBadgeIcon(event: WechatMiniprogram.BaseEvent) {
      const key = String(event.currentTarget.dataset.key || "award") as IconName;
      this.setData({ badgeIconKey: key });
    },

    async onSubmitModal() {
      if (this.data.busy || !this.properties.campusId) {
        return;
      }

      if (this.data.modalType === "rule") {
        const label = this.data.ruleLabel.trim();
        const points = Number(this.data.rulePoints.trim());
        const ruleLabelError = label ? "" : "请填写习惯积分快捷标签名称";
        const rulePointsError =
          Number.isInteger(points) && points >= 1 && points <= 100
            ? ""
            : "单次分值须为 1 至 100 的整数";
        if (ruleLabelError || rulePointsError) {
          this.setData({ ruleLabelError, rulePointsError, fieldError: "" });
          return;
        }

        this.setData({ busy: true, ruleLabelError: "", rulePointsError: "", fieldError: "" });
        try {
          if (this.data.editingId > 0) {
            await ApiClient.updateCampusHabitRule(this.properties.campusId, this.data.editingId, {
              label,
              points
            });
          } else {
            await ApiClient.createCampusHabitRule(this.properties.campusId, { label, points });
          }
          this.setData({ modalType: "", noticeMessage: "习惯积分快捷标签已保存。" });
          await this.loadConfig();
        } catch (error) {
          this.setData({ fieldError: formatApiError(error, "保存习惯积分标签失败") });
        } finally {
          this.setData({ busy: false });
        }
      } else if (this.data.modalType === "badge") {
        const name = this.data.badgeName.trim();
        const requiredPoints = Number(this.data.badgePoints.trim());
        const description = this.data.badgeDesc.trim();
        const badgeNameError = name ? "" : "请填写荣誉勋章名称";
        const badgePointsError =
          Number.isInteger(requiredPoints) && requiredPoints >= 1
            ? ""
            : "解锁所需累计正积分须为大于 0 的整数";
        if (badgeNameError || badgePointsError) {
          this.setData({ badgeNameError, badgePointsError, fieldError: "" });
          return;
        }

        this.setData({ busy: true, badgeNameError: "", badgePointsError: "", fieldError: "" });
        try {
          if (this.data.editingId > 0) {
            await ApiClient.updateCampusHonorBadge(this.properties.campusId, this.data.editingId, {
              name,
              icon_key: this.data.badgeIconKey,
              required_total_points: requiredPoints,
              description
            });
          } else {
            await ApiClient.createCampusHonorBadge(this.properties.campusId, {
              name,
              icon_key: this.data.badgeIconKey,
              required_total_points: requiredPoints,
              description
            });
          }
          this.setData({ modalType: "", noticeMessage: "荣誉勋章配置已保存。" });
          await this.loadConfig();
        } catch (error) {
          this.setData({ fieldError: formatApiError(error, "保存荣誉勋章失败") });
        } finally {
          this.setData({ busy: false });
        }
      }
    },

    onCloseModal() {
      this.setData({ modalType: "", fieldError: "" });
    },

    onStopPropagation() {
      // Keep taps inside modal from dismissing backdrop
    }
  }
});
