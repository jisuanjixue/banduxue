// Thin WeChat Mini Program presentation adapter for Campus Incentives Card.
// Delegates all config loading, modal validation, and campus-locked mutations to CampusIncentivesFlow.

import { mountWechatCampusIncentivesFlow } from "../../adapters/campus-incentives-wechat";
import { CampusIncentivesFlow } from "../../modules/campus-incentives-flow";
import { IconName } from "../../types/session";

interface FlowHolder {
  _flow?: CampusIncentivesFlow | null;
}

Component({
  properties: {
    campusId: {
      type: Number,
      value: 0
    }
  },

  data: {},

  observers: {
    campusId(campusId: number) {
      this.ensureFlow().setCampusId(campusId);
    }
  },

  lifetimes: {
    attached() {
      const holder = this as unknown as FlowHolder;
      const alreadyMounted = Boolean(holder._flow);
      const flow = this.ensureFlow();
      if (!alreadyMounted && this.properties.campusId > 0) {
        flow.setCampusId(this.properties.campusId);
      }
    },
    detached() {
      const holder = this as unknown as FlowHolder;
      holder._flow?.dispose();
      holder._flow = null;
    }
  },

  methods: {
    ensureFlow(): CampusIncentivesFlow {
      const holder = this as unknown as FlowHolder;
      if (!holder._flow) {
        holder._flow = mountWechatCampusIncentivesFlow(this);
      }
      return holder._flow;
    },

    onOpenCreateRule() {
      this.ensureFlow().openCreateRule();
    },

    onOpenEditRule(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().openEditRule(Number(event.currentTarget.dataset.id || 0));
    },

    onToggleRuleActive(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().toggleRuleActive(Number(event.currentTarget.dataset.id || 0));
    },

    onDeleteRule(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().deleteRule(Number(event.currentTarget.dataset.id || 0));
    },

    onOpenCreateBadge() {
      this.ensureFlow().openCreateBadge();
    },

    onOpenEditBadge(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().openEditBadge(Number(event.currentTarget.dataset.id || 0));
    },

    onToggleBadgeActive(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().toggleBadgeActive(Number(event.currentTarget.dataset.id || 0));
    },

    onDeleteBadge(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().deleteBadge(Number(event.currentTarget.dataset.id || 0));
    },

    onFieldInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.ensureFlow().setField(
        String(event.currentTarget.dataset.field || ""),
        event.detail?.value || ""
      );
    },

    onPickBadgeIcon(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().pickBadgeIcon(String(event.currentTarget.dataset.key || "award") as IconName);
    },

    onSubmitModal() {
      this.ensureFlow().submitModal();
    },

    onCloseModal() {
      this.ensureFlow().closeModal();
    }
  }
});
