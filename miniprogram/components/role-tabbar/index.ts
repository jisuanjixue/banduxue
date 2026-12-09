Component({
  properties: {
    tabs: {
      type: Array,
      value: []
    },
    activeTab: {
      type: String,
      value: ""
    }
  },

  methods: {
    onSelectTab(event: WechatMiniprogram.TouchEvent) {
      const key = String(event.currentTarget.dataset.key || "");
      if (!key) {
        return;
      }
      this.triggerEvent("change", { key });
    }
  }
});
