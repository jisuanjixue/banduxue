import { PinnedNextDayNote } from "../../types/daily-report";

Component({
  properties: {
    note: {
      type: Object,
      value: {} as Record<string, unknown>
    },
    disabled: {
      type: Boolean,
      value: false
    }
  },

  methods: {
    onTapAcknowledge() {
      const note = this.properties.note as unknown as PinnedNextDayNote | null;
      const reportId = note?.daily_report_id;
      if (!reportId || this.properties.disabled) {
        return;
      }
      this.triggerEvent("acknowledge", { reportId });
    }
  }
});
