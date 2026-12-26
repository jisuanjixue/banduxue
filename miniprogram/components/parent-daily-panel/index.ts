// Thin WeChat Mini Program presentation adapter for Parent Daily Home ("今日学情").
// Delegates all composite overview loading, feedback, leave mutations, and sibling-switch
// RequestGuard protection to ParentDailyFlow.

import { mountWechatParentDailyFlow } from "../../adapters/parent-daily-wechat";
import { ParentDailyFlow } from "../../modules/parent-daily-flow";

interface FlowHolder {
  _flow?: ParentDailyFlow | null;
}

Component({
  properties: {
    studentId: {
      type: Number,
      value: 0
    },
    initialDate: {
      type: String,
      value: ""
    },
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {},

  lifetimes: {
    attached() {
      this.ensureFlow().attach(this.properties.studentId, this.properties.initialDate);
    },
    detached() {
      const holder = this as unknown as FlowHolder;
      holder._flow?.dispose();
      holder._flow = null;
    }
  },

  observers: {
    "studentId, refreshNonce"(studentId: number) {
      if (studentId > 0) {
        this.ensureFlow().syncStudentContext(studentId, this.properties.initialDate);
      }
    },
    initialDate(dateStr: string) {
      if (dateStr) {
        this.ensureFlow().setInitialDate(dateStr);
      }
    }
  },

  methods: {
    ensureFlow(): ParentDailyFlow {
      const holder = this as unknown as FlowHolder;
      if (!holder._flow) {
        holder._flow = mountWechatParentDailyFlow(this);
      }
      return holder._flow;
    },

    onPreviewReportPhoto(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().previewReportPhoto(String(event.currentTarget.dataset.url || ""));
    },

    onSelectHistoryReportDate(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().selectHistoryReportDate(String(event.currentTarget.dataset.date || ""));
    },

    onOpenDailyPoster() {
      this.ensureFlow().openDailyPoster();
    },

    onTapReaction(event: WechatMiniprogram.BaseEvent) {
      this.ensureFlow().tapReaction(String(event.currentTarget.dataset.reaction || ""));
    },

    onNextDayNoteInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.ensureFlow().setNextDayNoteInput(event.detail?.value || "");
    },

    onSubmitNextDayNote() {
      this.ensureFlow().submitNextDayNote();
    },

    onDateChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.ensureFlow().selectDate(event.detail?.value || "");
    },

    onRefreshAttendance() {
      this.ensureFlow().refreshAttendance();
    },

    onOpenLeaveForm() {
      this.ensureFlow().openLeaveForm();
    },

    onCloseLeaveForm() {
      this.ensureFlow().closeLeaveForm();
    },

    onLeaveDateChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.ensureFlow().setLeaveDate(event.detail?.value || "");
    },

    onLeaveReasonInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.ensureFlow().setLeaveReason(event.detail?.value || "");
    },

    onPickQuickReason(event: WechatMiniprogram.TouchEvent) {
      this.ensureFlow().pickQuickReason(String(event.currentTarget.dataset.reason || ""));
    },

    onSubmitLeave() {
      this.ensureFlow().submitLeave();
    },

    onCancelLeave() {
      this.ensureFlow().cancelLeave();
    }
  }
});
