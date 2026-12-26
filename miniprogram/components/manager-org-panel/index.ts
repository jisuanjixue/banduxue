// Thin WeChat Mini Program presentation adapter for Manager Organization Panel.
// Delegates all state transitions, independent RequestGuards, and form validation to ManagerOrgFlow.

import { mountWechatManagerOrgFlow } from "../../adapters/manager-org-wechat";
import { ManagerOrgFlow } from "../../modules/manager-org-flow";

interface FlowHolder {
  _flow?: ManagerOrgFlow | null;
}

Component({
  data: {},

  lifetimes: {
    attached() {
      this.ensureFlow().loadAll();
    },
    detached() {
      const holder = this as unknown as FlowHolder;
      holder._flow?.dispose();
      holder._flow = null;
    }
  },

  methods: {
    ensureFlow(): ManagerOrgFlow {
      const holder = this as unknown as FlowHolder;
      if (!holder._flow) {
        holder._flow = mountWechatManagerOrgFlow(this);
      }
      return holder._flow;
    },

    onSwitchSection(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().switchSection(String(event.currentTarget.dataset.section || ""));
    },

    onSelectCampus(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().selectCampus(Number(event.currentTarget.dataset.id || 0));
    },

    onCloseDrawer() {
      this.ensureFlow().closeDrawer();
    },

    onFormInput(event: WechatMiniprogram.Input) {
      this.ensureFlow().setFormField(
        String(event.currentTarget.dataset.form || ""),
        String(event.currentTarget.dataset.field || ""),
        event.detail.value
      );
    },

    onCampusStatusChange(event: WechatMiniprogram.PickerChange) {
      this.ensureFlow().setCampusStatusIndex(Number(event.detail.value || 0));
    },

    onGradeChange(event: WechatMiniprogram.PickerChange) {
      this.ensureFlow().setGradeIndex(Number(event.detail.value || 0));
    },

    onLeadTutorChange(event: WechatMiniprogram.PickerChange) {
      this.ensureFlow().setLeadTutorIndex(Number(event.detail.value || 0));
    },

    onTutorCampusChange(event: WechatMiniprogram.PickerChange) {
      this.ensureFlow().selectTutorCampusIndex(Number(event.detail.value || 0));
    },

    onTutorGroupChange(event: WechatMiniprogram.PickerChange) {
      this.ensureFlow().setTutorGroupIndex(Number(event.detail.value || 0));
    },

    onOpenCreateCampus() {
      this.ensureFlow().openCreateCampus();
    },

    onOpenEditCampus(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().openEditCampus(Number(event.currentTarget.dataset.id || 0));
    },

    onOpenCreateSchoolClass() {
      this.ensureFlow().openCreateSchoolClass();
    },

    onOpenEditSchoolClass(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().openEditSchoolClass(Number(event.currentTarget.dataset.id || 0));
    },

    onOpenCreateCareGroup() {
      this.ensureFlow().openCreateCareGroup();
    },

    onOpenEditCareGroup(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().openEditCareGroup(Number(event.currentTarget.dataset.id || 0));
    },

    onOpenCreateTutor() {
      this.ensureFlow().openCreateTutor();
    },

    onOpenEditTutor(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().openEditTutor(Number(event.currentTarget.dataset.id || 0));
    },

    onToggleTutorActive(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().toggleTutorActive(Number(event.currentTarget.dataset.id || 0));
    },

    onSubmitDrawer() {
      this.ensureFlow().submitDrawer();
    }
  }
});
