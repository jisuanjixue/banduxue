// Pure TypeScript Campus Incentives (Habit Point Rules & Honor Badges) state-flow module.
// Owns campus-scoped config loading, rule/badge modal validation & CRUD, and mutation-time
// campusId locking so rapid campus switches never cross-contaminate lists or banners.

import { HabitPointRuleItem, HonorBadgeItem } from "../types/incentive";
import { IconName } from "../types/session";
import { formatApiError, RequestGuard } from "../utils/request-guard";

export interface BadgeIconOption {
  key: IconName;
  label: string;
}

export const BADGE_ICON_OPTIONS: BadgeIconOption[] = [
  { key: "award", label: "奖章" },
  { key: "sparkles", label: "星耀" },
  { key: "bookOpen", label: "书卷" },
  { key: "shield", label: "盾徽" },
  { key: "check", label: "达标" },
  { key: "heart", label: "暖心" }
];

export interface CampusIncentivesViewState {
  loading: boolean;
  busy: boolean;
  rules: HabitPointRuleItem[];
  badges: HonorBadgeItem[];
  badgeIconOptions: BadgeIconOption[];
  noticeMessage: string;
  errorMessage: string;
  modalType: "" | "rule" | "badge";
  editingId: number;
  ruleLabel: string;
  rulePoints: string;
  badgeName: string;
  badgeIconKey: IconName;
  badgePoints: string;
  badgeDesc: string;
  ruleLabelError: string;
  rulePointsError: string;
  badgeNameError: string;
  badgePointsError: string;
  fieldError: string;
}

export interface CampusIncentivesBackendPort {
  fetchCampusHabitRules(campusId: number): Promise<{ habit_point_rules: HabitPointRuleItem[] }>;
  fetchCampusHonorBadges(campusId: number): Promise<{ honor_badges: HonorBadgeItem[] }>;
  createCampusHabitRule(
    campusId: number,
    payload: { label: string; points: number }
  ): Promise<unknown>;
  updateCampusHabitRule(
    campusId: number,
    id: number,
    payload: Partial<{ label: string; points: number; active: boolean }>
  ): Promise<unknown>;
  deleteCampusHabitRule(campusId: number, id: number): Promise<unknown>;
  createCampusHonorBadge(
    campusId: number,
    payload: {
      name: string;
      icon_key: IconName;
      required_total_points: number;
      description: string;
    }
  ): Promise<unknown>;
  updateCampusHonorBadge(
    campusId: number,
    id: number,
    payload: Partial<{
      name: string;
      icon_key: IconName;
      required_total_points: number;
      description: string;
      active: boolean;
    }>
  ): Promise<unknown>;
  deleteCampusHonorBadge(campusId: number, id: number): Promise<unknown>;
}

export interface CampusIncentivesSink {
  render(patch: Partial<CampusIncentivesViewState>): void;
}

export interface CampusIncentivesFlow {
  getState(): CampusIncentivesViewState;
  dispose(): void;
  setCampusId(campusId: number): Promise<void>;
  loadConfig(campusId?: number): Promise<void>;
  openCreateRule(): void;
  openEditRule(id: number): void;
  toggleRuleActive(id: number): Promise<void>;
  deleteRule(id: number): Promise<void>;
  openCreateBadge(): void;
  openEditBadge(id: number): void;
  toggleBadgeActive(id: number): Promise<void>;
  deleteBadge(id: number): Promise<void>;
  setField(field: string, value: string): void;
  pickBadgeIcon(key: IconName): void;
  submitModal(): Promise<void>;
  closeModal(): void;
}

function createInitialState(): CampusIncentivesViewState {
  return {
    loading: false,
    busy: false,
    rules: [],
    badges: [],
    badgeIconOptions: BADGE_ICON_OPTIONS,
    noticeMessage: "",
    errorMessage: "",
    modalType: "",
    editingId: 0,
    ruleLabel: "",
    rulePoints: "3",
    badgeName: "",
    badgeIconKey: "award",
    badgePoints: "50",
    badgeDesc: "",
    ruleLabelError: "",
    rulePointsError: "",
    badgeNameError: "",
    badgePointsError: "",
    fieldError: ""
  };
}

export function createCampusIncentivesFlow(
  backend: CampusIncentivesBackendPort,
  sink: CampusIncentivesSink
): CampusIncentivesFlow {
  let state: CampusIncentivesViewState = createInitialState();
  let currentCampusId = 0;
  const loadGuard = new RequestGuard();
  let disposed = false;

  function patch(next: Partial<CampusIncentivesViewState>): void {
    if (disposed) {
      return;
    }
    state = { ...state, ...next };
    sink.render(next);
  }

  async function loadConfig(campusId?: number): Promise<void> {
    const targetCampusId = campusId ?? currentCampusId;
    if (!targetCampusId || disposed) {
      return;
    }
    const token = loadGuard.next();
    patch({ loading: true, errorMessage: "" });
    try {
      const [rulesRes, badgesRes] = await Promise.all([
        backend.fetchCampusHabitRules(targetCampusId),
        backend.fetchCampusHonorBadges(targetCampusId)
      ]);
      if (disposed || !loadGuard.isCurrent(token) || currentCampusId !== targetCampusId) {
        return;
      }
      patch({
        rules: rulesRes.habit_point_rules || [],
        badges: badgesRes.honor_badges || []
      });
    } catch (error) {
      if (!disposed && loadGuard.isCurrent(token) && currentCampusId === targetCampusId) {
        patch({
          errorMessage: formatApiError(error, "加载校区习惯积分与荣誉勋章配置失败")
        });
      }
    } finally {
      if (!disposed && loadGuard.isCurrent(token)) {
        patch({ loading: false });
      }
    }
  }

  return {
    getState() {
      return state;
    },

    dispose() {
      disposed = true;
      loadGuard.invalidate();
    },

    async setCampusId(campusId: number) {
      currentCampusId = campusId > 0 ? campusId : 0;
      if (currentCampusId > 0) {
        patch({ noticeMessage: "", errorMessage: "", modalType: "", fieldError: "" });
        await loadConfig(currentCampusId);
      } else {
        loadGuard.invalidate();
        patch({
          loading: false,
          rules: [],
          badges: [],
          modalType: "",
          noticeMessage: "",
          errorMessage: "",
          fieldError: ""
        });
      }
    },

    loadConfig,

    openCreateRule() {
      patch({
        modalType: "rule",
        editingId: 0,
        ruleLabel: "",
        rulePoints: "3",
        ruleLabelError: "",
        rulePointsError: "",
        fieldError: ""
      });
    },

    openEditRule(id: number) {
      const item = state.rules.find((r) => r.id === id);
      if (!item) {
        return;
      }
      patch({
        modalType: "rule",
        editingId: item.id,
        ruleLabel: item.label,
        rulePoints: String(item.points),
        ruleLabelError: "",
        rulePointsError: "",
        fieldError: ""
      });
    },

    async toggleRuleActive(id: number) {
      const item = state.rules.find((r) => r.id === id);
      const targetCampusId = currentCampusId;
      if (!item || !targetCampusId || state.busy || disposed) {
        return;
      }
      patch({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        await backend.updateCampusHabitRule(targetCampusId, id, {
          active: !item.active
        });
        if (!disposed && currentCampusId === targetCampusId) {
          await loadConfig(targetCampusId);
        }
      } catch (error) {
        if (!disposed && currentCampusId === targetCampusId) {
          patch({ errorMessage: formatApiError(error, "更新习惯积分标签状态失败") });
        }
      } finally {
        if (!disposed) {
          patch({ busy: false });
        }
      }
    },

    async deleteRule(id: number) {
      const targetCampusId = currentCampusId;
      if (!id || !targetCampusId || state.busy || disposed) {
        return;
      }
      patch({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        await backend.deleteCampusHabitRule(targetCampusId, id);
        if (!disposed && currentCampusId === targetCampusId) {
          patch({ noticeMessage: "已删除该习惯积分快捷标签。" });
          await loadConfig(targetCampusId);
        }
      } catch (error) {
        if (!disposed && currentCampusId === targetCampusId) {
          patch({ errorMessage: formatApiError(error, "删除习惯积分标签失败") });
        }
      } finally {
        if (!disposed) {
          patch({ busy: false });
        }
      }
    },

    openCreateBadge() {
      patch({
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

    openEditBadge(id: number) {
      const item = state.badges.find((b) => b.id === id);
      if (!item) {
        return;
      }
      patch({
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

    async toggleBadgeActive(id: number) {
      const item = state.badges.find((b) => b.id === id);
      const targetCampusId = currentCampusId;
      if (!item || !targetCampusId || state.busy || disposed) {
        return;
      }
      patch({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        await backend.updateCampusHonorBadge(targetCampusId, id, {
          active: !item.active
        });
        if (!disposed && currentCampusId === targetCampusId) {
          await loadConfig(targetCampusId);
        }
      } catch (error) {
        if (!disposed && currentCampusId === targetCampusId) {
          patch({ errorMessage: formatApiError(error, "更新荣誉勋章状态失败") });
        }
      } finally {
        if (!disposed) {
          patch({ busy: false });
        }
      }
    },

    async deleteBadge(id: number) {
      const targetCampusId = currentCampusId;
      if (!id || !targetCampusId || state.busy || disposed) {
        return;
      }
      patch({ busy: true, errorMessage: "", noticeMessage: "" });
      try {
        await backend.deleteCampusHonorBadge(targetCampusId, id);
        if (!disposed && currentCampusId === targetCampusId) {
          patch({ noticeMessage: "已删除该荣誉勋章配置（已解锁学员历史荣誉保留）。" });
          await loadConfig(targetCampusId);
        }
      } catch (error) {
        if (!disposed && currentCampusId === targetCampusId) {
          patch({ errorMessage: formatApiError(error, "删除荣誉勋章失败") });
        }
      } finally {
        if (!disposed) {
          patch({ busy: false });
        }
      }
    },

    setField(field: string, value: string) {
      if (!field) {
        return;
      }
      const next: Partial<CampusIncentivesViewState> = { fieldError: "" };
      if (field === "ruleLabel") {
        next.ruleLabel = value;
        next.ruleLabelError = "";
      } else if (field === "rulePoints") {
        next.rulePoints = value;
        next.rulePointsError = "";
      } else if (field === "badgeName") {
        next.badgeName = value;
        next.badgeNameError = "";
      } else if (field === "badgePoints") {
        next.badgePoints = value;
        next.badgePointsError = "";
      } else if (field === "badgeDesc") {
        next.badgeDesc = value;
      }
      patch(next);
    },

    pickBadgeIcon(key: IconName) {
      patch({ badgeIconKey: key });
    },

    async submitModal() {
      const targetCampusId = currentCampusId;
      if (state.busy || !targetCampusId || disposed) {
        return;
      }

      if (state.modalType === "rule") {
        const label = state.ruleLabel.trim();
        const points = Number(state.rulePoints.trim());
        const ruleLabelError = label ? "" : "请填写习惯积分快捷标签名称";
        const rulePointsError =
          Number.isInteger(points) && points >= 1 && points <= 100
            ? ""
            : "单次分值须为 1 至 100 的整数";
        if (ruleLabelError || rulePointsError) {
          patch({ ruleLabelError, rulePointsError, fieldError: "" });
          return;
        }

        patch({ busy: true, ruleLabelError: "", rulePointsError: "", fieldError: "" });
        try {
          if (state.editingId > 0) {
            await backend.updateCampusHabitRule(targetCampusId, state.editingId, {
              label,
              points
            });
          } else {
            await backend.createCampusHabitRule(targetCampusId, { label, points });
          }
          if (!disposed && currentCampusId === targetCampusId) {
            patch({ modalType: "", noticeMessage: "习惯积分快捷标签已保存。" });
            await loadConfig(targetCampusId);
          }
        } catch (error) {
          if (!disposed && currentCampusId === targetCampusId) {
            patch({ fieldError: formatApiError(error, "保存习惯积分标签失败") });
          }
        } finally {
          if (!disposed) {
            patch({ busy: false });
          }
        }
      } else if (state.modalType === "badge") {
        const name = state.badgeName.trim();
        const requiredPoints = Number(state.badgePoints.trim());
        const description = state.badgeDesc.trim();
        const badgeNameError = name ? "" : "请填写荣誉勋章名称";
        const badgePointsError =
          Number.isInteger(requiredPoints) && requiredPoints >= 1
            ? ""
            : "解锁所需累计正积分须为大于 0 的整数";
        if (badgeNameError || badgePointsError) {
          patch({ badgeNameError, badgePointsError, fieldError: "" });
          return;
        }

        patch({ busy: true, badgeNameError: "", badgePointsError: "", fieldError: "" });
        try {
          if (state.editingId > 0) {
            await backend.updateCampusHonorBadge(targetCampusId, state.editingId, {
              name,
              icon_key: state.badgeIconKey,
              required_total_points: requiredPoints,
              description
            });
          } else {
            await backend.createCampusHonorBadge(targetCampusId, {
              name,
              icon_key: state.badgeIconKey,
              required_total_points: requiredPoints,
              description
            });
          }
          if (!disposed && currentCampusId === targetCampusId) {
            patch({ modalType: "", noticeMessage: "荣誉勋章配置已保存。" });
            await loadConfig(targetCampusId);
          }
        } catch (error) {
          if (!disposed && currentCampusId === targetCampusId) {
            patch({ fieldError: formatApiError(error, "保存荣誉勋章失败") });
          }
        } finally {
          if (!disposed) {
            patch({ busy: false });
          }
        }
      }
    },

    closeModal() {
      patch({ modalType: "", fieldError: "" });
    }
  };
}
