import { SessionService } from "./services/session";

export interface BanduxueAppOption {
  globalData: {
    statusBarHeight: number;
    navBarHeight: number;
    capsuleRightOffset: number;
  };
}

App<BanduxueAppOption>({
  globalData: {
    statusBarHeight: 20,
    navBarHeight: 44,
    capsuleRightOffset: 96
  },

  onLaunch(options: WechatMiniprogram.App.LaunchShowOption): void {
    try {
      const windowInfo = wx.getWindowInfo();
      const menuRect = wx.getMenuButtonBoundingClientRect();
      const statusBarHeight = Math.round(windowInfo.statusBarHeight || 20);
      const navGap = Math.max(4, Math.round(menuRect.top - statusBarHeight));
      const navBarHeight = Math.round(menuRect.height + navGap * 2);
      const capsuleRightOffset = Math.round(windowInfo.windowWidth - menuRect.left + 8);

      this.globalData.statusBarHeight = statusBarHeight;
      this.globalData.navBarHeight = Math.max(48, navBarHeight);
      this.globalData.capsuleRightOffset = Math.max(96, capsuleRightOffset);
    } catch {
      // Safe fallback metrics for simulator or older base libraries
      this.globalData.statusBarHeight = 20;
      this.globalData.navBarHeight = 48;
      this.globalData.capsuleRightOffset = 96;
    }

    const launchingInvitePage = options?.path === "pages/invite-bind/index";
    if (!launchingInvitePage && !SessionService.isAuthenticated()) {
      wx.reLaunch({ url: "/pages/login/index" });
    }
  }
});
