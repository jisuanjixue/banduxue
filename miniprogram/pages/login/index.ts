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
    devCustomPhone: "",
    devPhoneError: "",
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin
  },

  onToggleDevDrawer() {
    if (!this.data.enableDevMockLogin || this.data.loading) {
      return;
    }
    this.setData({
      devDrawerExpanded: !this.data.devDrawerExpanded,
      devPhoneError: ""
    });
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
    if (!this.data.enableDevMockLogin || this.data.loading) {
      return;
    }
    const phone = String(event.currentTarget.dataset.phone || "");
    if (!phone) {
      return;
    }
    if (this.data.devPhoneError) {
      this.setData({ devPhoneError: "" });
    }
    await this.performLogin(`mock_phone:${phone}`);
  },

  onDevCustomPhoneInput(event: WechatMiniprogram.Input) {
    if (!this.data.enableDevMockLogin) {
      return;
    }
    this.setData({
      devCustomPhone: event.detail.value,
      devPhoneError: ""
    });
  },

  // 仅在 develop 版本且格式为 1 开头的 11 位纯数字时，复用 mock_phone 模拟登录通道。
  async onDevCustomPhoneLogin() {
    if (!this.data.enableDevMockLogin || this.data.loading) {
      return;
    }
    const phone = this.data.devCustomPhone.trim();
    if (!/^1\d{10}$/.test(phone)) {
      this.setData({ devPhoneError: "请输入以 1 开头的 11 位纯数字测试手机号" });
      return;
    }
    this.setData({ devPhoneError: "" });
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
