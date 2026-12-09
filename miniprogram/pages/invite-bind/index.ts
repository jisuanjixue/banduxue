import { ENV_CONFIG } from "../../config/env";
import { ApiClient, ApiRequestError } from "../../services/api";
import { AuthStore } from "../../services/auth-store";
import { ParentInvitationPreview } from "../../types/family";

interface PhoneNumberEventDetail {
  code?: string;
}

const RELATION_PRESETS = ["妈妈", "爸爸", "爷爷", "奶奶", "外公", "外婆"];

Page({
  data: {
    token: "",
    loading: true,
    submitting: false,
    isAuthenticated: false,
    enableDevMockLogin: ENV_CONFIG.enableDevMockLogin,
    preview: null as ParentInvitationPreview | null,
    relationPresets: RELATION_PRESETS,
    relationLabel: "妈妈",
    relationError: "",
    devMockPhone: "13900004888",
    errorMessage: ""
  },

  onLoad(options: Record<string, string | undefined>) {
    const token = String(options.token || "").trim();
    this.setData({
      token,
      isAuthenticated: AuthStore.isAuthenticated()
    });
    if (!token) {
      this.setData({ loading: false, preview: { valid: false, reason: "缺少邀请参数" } });
      return;
    }
    this.loadPreview(token);
  },

  async loadPreview(token: string) {
    this.setData({ loading: true, errorMessage: "" });
    try {
      const { invitation } = await ApiClient.previewParentInvitation(token);
      this.setData({ preview: invitation });
    } catch (error) {
      const reason =
        error instanceof ApiRequestError ? error.message : "无法读取绑定邀请信息，请稍后重试";
      this.setData({ preview: { valid: false, reason } });
    } finally {
      this.setData({ loading: false });
    }
  },

  onSelectRelation(event: WechatMiniprogram.TouchEvent) {
    const label = String(event.currentTarget.dataset.label || "");
    this.setData({ relationLabel: label, relationError: "", errorMessage: "" });
  },

  onRelationInput(event: WechatMiniprogram.Input) {
    this.setData({ relationLabel: event.detail.value, relationError: "", errorMessage: "" });
  },

  onDevPhoneInput(event: WechatMiniprogram.Input) {
    this.setData({ devMockPhone: event.detail.value, errorMessage: "" });
  },

  validateRelation(): string | null {
    const trimmed = this.data.relationLabel.trim();
    if (!trimmed) {
      this.setData({ relationError: "请选择或填写您与学员的称谓" });
      return null;
    }
    return trimmed;
  },

  async onAcceptWithCurrentSession() {
    const relation = this.validateRelation();
    if (!relation || this.data.submitting) {
      return;
    }
    await this.acceptInvitation(relation);
  },

  async onPhoneAuthAndBind(event: WechatMiniprogram.CustomEvent<PhoneNumberEventDetail>) {
    const relation = this.validateRelation();
    if (!relation || this.data.submitting) {
      return;
    }
    const phoneCode = event.detail?.code;
    if (!phoneCode) {
      this.setData({ errorMessage: "您取消了手机号授权，请允许授权后完成绑定" });
      return;
    }
    await this.loginAndAccept(phoneCode, relation);
  },

  async onDevMockBind() {
    const relation = this.validateRelation();
    if (!relation || this.data.submitting) {
      return;
    }
    const phone = this.data.devMockPhone.trim();
    if (!/^1\d{10}$/.test(phone)) {
      this.setData({ errorMessage: "请输入有效的 11 位测试手机号" });
      return;
    }
    await this.loginAndAccept(`mock_phone:${phone}`, relation);
  },

  async loginAndAccept(phoneCode: string, relation: string) {
    this.setData({ submitting: true, errorMessage: "" });
    try {
      const loginCode = await this.fetchLoginCode();
      const session = await ApiClient.loginWithWechatPhone(loginCode, phoneCode);
      AuthStore.saveSession(session);
      this.setData({ isAuthenticated: true });
      await this.acceptInvitation(relation);
    } catch (error) {
      const message =
        error instanceof ApiRequestError || error instanceof Error
          ? error.message
          : "授权登录失败，请重试";
      this.setData({ errorMessage: message, submitting: false });
    }
  },

  async acceptInvitation(relation: string) {
    this.setData({ submitting: true, errorMessage: "" });
    try {
      const res = await ApiClient.acceptParentInvitation(this.data.token, relation);
      AuthStore.saveSession(res.session);
      wx.showToast({
        title: res.already_bound ? "您已绑定该学员" : "绑定成功，已进入家长视角",
        icon: "none"
      });
      wx.reLaunch({ url: "/pages/workspace/index" });
    } catch (error) {
      const message =
        error instanceof ApiRequestError ? error.message : "绑定失败，请稍后重试";
      this.setData({ errorMessage: message });
    } finally {
      this.setData({ submitting: false });
    }
  },

  fetchLoginCode(): Promise<string> {
    return new Promise((resolve, reject) => {
      wx.login({
        success: (res) => {
          if (res.code) {
            resolve(res.code);
          } else if (ENV_CONFIG.enableDevMockLogin) {
            resolve("wx_dev_invite_login");
          } else {
            reject(new Error("未能获取微信登录凭证"));
          }
        },
        fail: () => {
          if (ENV_CONFIG.enableDevMockLogin) {
            resolve("wx_dev_invite_login");
          } else {
            reject(new Error("微信登录接口调用失败"));
          }
        }
      });
    });
  },

  onGoHome() {
    wx.reLaunch({ url: "/pages/workspace/index" });
  }
});
