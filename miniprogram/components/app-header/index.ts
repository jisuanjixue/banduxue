import { BanduxueAppOption } from "../../app";

Component({
  properties: {
    title: {
      type: String,
      value: "伴读学"
    },
    roleLabel: {
      type: String,
      value: ""
    },
    showRolePill: {
      type: Boolean,
      value: false
    },
    canSwitchRoles: {
      type: Boolean,
      value: false
    },
    showBack: {
      type: Boolean,
      value: false
    }
  },

  data: {
    statusBarHeight: 20,
    navBarHeight: 44,
    capsuleRightOffset: 96,
    totalHeight: 64
  },

  lifetimes: {
    attached() {
      const app = getApp<BanduxueAppOption>();
      const statusBarHeight = app?.globalData?.statusBarHeight ?? 20;
      const navBarHeight = app?.globalData?.navBarHeight ?? 44;
      const capsuleRightOffset = app?.globalData?.capsuleRightOffset ?? 96;
      this.setData({
        statusBarHeight,
        navBarHeight,
        capsuleRightOffset,
        totalHeight: statusBarHeight + navBarHeight
      });
    }
  },

  methods: {
    onTapRolePill() {
      this.triggerEvent("roleswitch");
    },

    onTapBack() {
      wx.navigateBack({
        fail: () => {
          wx.reLaunch({ url: "/pages/workspace/index" });
        }
      });
    }
  }
});
