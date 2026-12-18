// Shared Variant A overlay adapter wrapping TDesign t-popup for smooth transitions
// and background scroll lock while preserving canonical z-index tiering, 84vh WeChat
// capsule clearance, safe-area inset padding, 88x88rpx close hit target, and dual slots.
type ZTier = "sheet" | "modal" | "top";

// Canonical overlay z-index tiers matching app.wxss (--z-sheet / --z-modal / --z-drawer-top).
// Overlay backdrop stays strictly 1 layer below its own popup (299/399/499), above header/tabbar (100),
// and well below TDesign global dialog/toast/message layers (11500/12000/15000).
const Z_TIER_MAP: Record<ZTier, number> = {
  sheet: 300,
  modal: 400,
  top: 500
};

function resolveZIndex(tier: string): number {
  if (tier === "modal" || tier === "top" || tier === "sheet") {
    return Z_TIER_MAP[tier];
  }
  return Z_TIER_MAP.sheet;
}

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

  data: {
    popupZIndex: Z_TIER_MAP.sheet,
    overlayProps: {
      zIndex: Z_TIER_MAP.sheet - 1
    }
  },

  lifetimes: {
    attached() {
      const popupZIndex = resolveZIndex(this.properties.zTier);
      if (popupZIndex !== this.data.popupZIndex) {
        this.setData({
          popupZIndex,
          overlayProps: {
            zIndex: popupZIndex - 1
          }
        });
      }
    }
  },

  observers: {
    zTier(tier: string) {
      const popupZIndex = resolveZIndex(tier);
      if (popupZIndex !== this.data.popupZIndex) {
        this.setData({
          popupZIndex,
          overlayProps: {
            zIndex: popupZIndex - 1
          }
        });
      }
    }
  },

  methods: {
    onPopupVisibleChange(event: WechatMiniprogram.CustomEvent<{ visible?: boolean }>) {
      if (!event.detail || !event.detail.visible) {
        this.triggerEvent("close");
      }
    },

    onCloseTap() {
      this.triggerEvent("close");
    },

    onPreventTouchMove() {
      // Absorb touchmove on non-scrollable chrome (handle, header, static body, footer)
      // to prevent background page scroll-through where t-popup only guards its direct target.
    }
  }
});
