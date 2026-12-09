import { ENV_CONFIG } from "../config/env";

// Shared WeChat wx.login Promise helper; only falls back to a dev code in `develop` builds.
export function fetchWechatLoginCode(): Promise<string> {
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
