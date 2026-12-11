// Shared Variant A overlay deep module owning fixed backdrop geometry,
// canonical z-index tiering, 84vh WeChat capsule clearance, safe-area inset padding,
// 88x88rpx close hit target, and tap-propagation isolation for all sheets and dialogs.
Component({
  options: {
    multipleSlots: true
  },

  properties: {
    visible: {
      type: Boolean,
      value: false
    },
    mode: {
      type: String,
      value: "sheet" // "sheet" (bottom drawer) | "dialog" (centered modal)
    },
    zTier: {
      type: String,
      value: "sheet" // "sheet" (300) | "modal" (400) | "top" (500)
    },
    title: {
      type: String,
      value: ""
    },
    subtitle: {
      type: String,
      value: ""
    },
    closeAriaLabel: {
      type: String,
      value: "关闭弹窗"
    },
    scrollable: {
      type: Boolean,
      value: true
    },
    hasFooter: {
      type: Boolean,
      value: false
    }
  },

  methods: {
    onBackdropTap() {
      this.triggerEvent("close");
    },

    onCloseTap() {
      this.triggerEvent("close");
    },

    onStopPropagation() {
      // Absorb interior taps so the backdrop dismiss handler never fires accidentally.
    }
  }
});
