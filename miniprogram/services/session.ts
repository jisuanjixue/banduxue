// Production WeChat Mini Program adapter for the headless ClientSession module.
// Preserves the `SessionService` singleton interface for all existing pages and adapters
// while binding WeChat StorageSync, wx.login, wx.reLaunch, and ApiClient auth handlers.

import { ENV_CONFIG } from "../config/env";
import {
  ClientSession,
  ClientSessionBackendPort,
  ClientSessionLoginPort,
  ClientSessionNavPort,
  ClientSessionStoragePort,
  createClientSession
} from "../modules/client-session";
import { ApiClient, bindApiAuthHandlers } from "./api";

const wechatStorageAdapter: ClientSessionStoragePort = {
  get<T>(key: string): T | null {
    const raw = wx.getStorageSync(key) as T | "";
    return raw === "" || raw === undefined || raw === null ? null : raw;
  },
  set<T>(key: string, value: T): void {
    wx.setStorageSync(key, value);
  },
  remove(key: string): void {
    wx.removeStorageSync(key);
  }
};

const wechatLoginAdapter: ClientSessionLoginPort = {
  getLoginCode(): Promise<string> {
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
};

const wechatNavAdapter: ClientSessionNavPort = {
  reLaunch(url: string): void {
    wx.reLaunch({ url });
  }
};

const wechatSessionBackend: ClientSessionBackendPort = {
  loginWithWechatPhone: (loginCode, phoneCode, referral, options) =>
    ApiClient.loginWithWechatPhone(loginCode, phoneCode, referral, options),
  loginWithPilotOpenid: (loginCode, options) =>
    ApiClient.loginWithPilotOpenid(loginCode, options),
  fetchSession: () => ApiClient.fetchSession(),
  switchActiveRole: (targetRole) => ApiClient.switchActiveRole(targetRole),
  updateProfile: (displayName) => ApiClient.updateProfile(displayName),
  logout: () => ApiClient.logout()
};

export const SessionService: ClientSession = createClientSession({
  storage: wechatStorageAdapter,
  login: wechatLoginAdapter,
  nav: wechatNavAdapter,
  backend: wechatSessionBackend
});

bindApiAuthHandlers({
  getToken: () => SessionService.getToken(),
  onUnauthorized: () => SessionService.clear()
});
