import { ENV_CONFIG } from "../../config/env";
import { ApiRequestError } from "../../services/api";
import { SessionService } from "../../services/session";
import { queueToast } from "../../utils/feedback";

interface PhoneNumberEventDetail {
  code?: string;
  errMsg?: string;
}

Page({
  data: {
    loading: false,
    errorMessage: "",
    devDrawerExpanded: false,
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin
  },

  onToggleDevDrawer() {
    this.setData({ devDrawerExpanded: !this.data.devDrawerExpanded });
  },

  onLoad(options?: Record<string, string | undefined>) {
    const referral = SessionService.extractReferralFromQuery(options);
    if (referral) {
      SessionService.captureReferralIfAbsent(referral);
    }
    if (SessionService.isAuthenticated()) {
      wx.reLaunch({ url: "/pages/workspace/index" });
    }
  },

  async onGetPhoneNumber(event: WechatMiniprogram.CustomEvent<PhoneNumberEventDetail>) {
    const phoneCode = event.detail?.code;
    if (!phoneCode) {
      this.setData({ errorMessage: "您取消了手机号授权，请允许授权后继续登录" });
      return;
    }

    await this.performLogin(phoneCode);
  },

  async onDevMockLogin(event: WechatMiniprogram.TouchEvent) {
    const phone = String(event.currentTarget.dataset.phone || "");
    if (!phone) {
      return;
    }
    await this.performLogin(`mock_phone:${phone}`);
  },

  async performLogin(phoneCode: string) {
    if (this.data.loading) {
      return;
    }

    this.setData({ loading: true, errorMessage: "" });

    try {
      const session = await SessionService.loginWithPhoneCode(phoneCode);

      queueToast(`已进入${session.user.active_role_label}`);
      wx.reLaunch({ url: "/pages/workspace/index" });
    } catch (error) {
      const message =
        error instanceof ApiRequestError || error instanceof Error
          ? error.message
          : "登录遇到异常，请确认服务端运行后重试";
      this.setData({ errorMessage: message });
    } finally {
      this.setData({ loading: false });
    }
  }
});
