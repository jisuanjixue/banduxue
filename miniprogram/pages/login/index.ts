import { ENV_CONFIG } from "../../config/env";
import { ApiClient, ApiRequestError } from "../../services/api";
import { AuthStore } from "../../services/auth-store";

interface PhoneNumberEventDetail {
  code?: string;
  errMsg?: string;
}

Page({
  data: {
    loading: false,
    errorMessage: "",
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin
  },

  onLoad() {
    if (AuthStore.isAuthenticated()) {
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
      const loginCode = await this.fetchWechatLoginCode();
      const session = await ApiClient.loginWithWechatPhone(loginCode, phoneCode);
      AuthStore.saveSession(session);

      wx.showToast({
        title: `已进入${session.user.active_role_label}`,
        icon: "none"
      });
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
  },

  fetchWechatLoginCode(): Promise<string> {
    return new Promise((resolve, reject) => {
      wx.login({
        success: (res) => {
          if (res.code) {
            resolve(res.code);
          } else if (ENV_CONFIG.enableDevMockLogin) {
            resolve("wx_dev_login_code");
          } else {
            reject(new Error("未能获取微信登录凭证，请稍后重试"));
          }
        },
        fail: () => {
          if (ENV_CONFIG.enableDevMockLogin) {
            resolve("wx_dev_login_code");
          } else {
            reject(new Error("微信登录接口调用失败，请检查网络后重试"));
          }
        }
      });
    });
  }
});
