import { ENV_CONFIG } from "../config/env";
import { ReferralAttributionInput } from "../types/acquisition";
import { SessionPayload, UserRoleKey } from "../types/session";
import { ApiClient, ApiRequestError, bindApiAuthHandlers } from "./api";

const TOKEN_STORAGE_KEY = "banduxue_auth_token";
const SESSION_STORAGE_KEY = "banduxue_session_payload";
const PENDING_REFERRAL_KEY = "banduxue_pending_referral";

function fetchWechatLoginCode(): Promise<string> {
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

// Single deep Client Session module collapsing local token storage, wx.login exchange,
// cached-then-fresh session bootstrap, perspective switching, profile updates, and logout.
export const SessionService = {
  getToken(): string {
    return (wx.getStorageSync(TOKEN_STORAGE_KEY) as string) || "";
  },

  getSession(): SessionPayload | null {
    const raw = wx.getStorageSync(SESSION_STORAGE_KEY) as SessionPayload | "";
    return raw ? raw : null;
  },

  saveSession(payload: SessionPayload): void {
    if (payload.token) {
      wx.setStorageSync(TOKEN_STORAGE_KEY, payload.token);
    }
    const existingToken = payload.token || this.getToken();
    wx.setStorageSync(SESSION_STORAGE_KEY, {
      ...payload,
      token: existingToken
    });
  },

  clear(): void {
    wx.removeStorageSync(TOKEN_STORAGE_KEY);
    wx.removeStorageSync(SESSION_STORAGE_KEY);
    wx.removeStorageSync(PENDING_REFERRAL_KEY);
  },

  isAuthenticated(): boolean {
    return Boolean(this.getToken() && this.getSession());
  },

  getActiveRole(): UserRoleKey {
    const session = this.getSession();
    return session ? session.user.active_role : "guest";
  },

  extractReferralFromQuery(
    query?: Record<string, string | undefined> | null
  ): ReferralAttributionInput | null {
    if (!query) {
      return null;
    }
    const rawRef = String(query.ref || query.referral_code || "").trim();
    let rawScene = "";
    if (query.scene) {
      try {
        rawScene = decodeURIComponent(String(query.scene)).trim();
      } catch {
        rawScene = String(query.scene).trim();
      }
    }
    const refParentId = Number(query.referrer_parent_id || 0);
    const refStudentId = Number(query.referrer_student_id || 0);

    if (!rawRef && !rawScene && !(refParentId > 0 && refStudentId > 0)) {
      return null;
    }
    return {
      referral_code: rawRef || undefined,
      scene: rawScene || undefined,
      referrer_parent_id: refParentId > 0 ? refParentId : undefined,
      referrer_student_id: refStudentId > 0 ? refStudentId : undefined
    };
  },

  getPendingReferral(): ReferralAttributionInput | null {
    const raw = wx.getStorageSync(PENDING_REFERRAL_KEY) as ReferralAttributionInput | "";
    return raw && typeof raw === "object" ? raw : null;
  },

  clearPendingReferral(): void {
    wx.removeStorageSync(PENDING_REFERRAL_KEY);
  },

  // Locks the FIRST valid referral launch parameter locally until authenticated so
  // subsequent taps without query params still preserve referrer attribution.
  captureReferralIfAbsent(input: ReferralAttributionInput | null): void {
    if (!input) {
      return;
    }
    const hasSignal = Boolean(
      input.referral_code || input.scene || (input.referrer_parent_id && input.referrer_student_id)
    );
    if (!hasSignal || this.getPendingReferral()) {
      return;
    }
    wx.setStorageSync(PENDING_REFERRAL_KEY, input);
  },

  async loginWithPhoneCode(
    phoneCode: string,
    explicitReferral?: ReferralAttributionInput | null,
    options?: { skipGuestLead?: boolean }
  ): Promise<SessionPayload> {
    const loginCode = await fetchWechatLoginCode();
    const referral = options?.skipGuestLead ? null : explicitReferral || this.getPendingReferral();
    const session = await ApiClient.loginWithWechatPhone(loginCode, phoneCode, referral, options);
    this.saveSession(session);
    // Clear local pending referral once server has processed/locked attribution to prevent cross-account leakage.
    this.clearPendingReferral();
    return session;
  },

  async bootstrapAuthenticatedSession(
    onCached: (session: SessionPayload) => void,
    onFresh: (session: SessionPayload) => void,
    options: { allowGuestLanding?: boolean } = {}
  ): Promise<SessionPayload | null> {
    const cached = this.getSession();
    if (!cached) {
      if (!options.allowGuestLanding) {
        wx.reLaunch({ url: "/pages/login/index" });
      }
      return null;
    }

    onCached(cached);

    try {
      const fresh = await ApiClient.fetchSession();
      this.saveSession(fresh);
      onFresh(fresh);
      return fresh;
    } catch (error) {
      if (error instanceof ApiRequestError && error.statusCode === 401) {
        if (!options.allowGuestLanding) {
          wx.reLaunch({ url: "/pages/login/index" });
        }
        return null;
      }
      throw error;
    }
  },

  async switchActiveRole(targetRole: UserRoleKey): Promise<SessionPayload> {
    const updated = await ApiClient.switchActiveRole(targetRole);
    this.saveSession(updated);
    return updated;
  },

  async updateProfile(displayName: string): Promise<SessionPayload> {
    const updated = await ApiClient.updateProfile(displayName);
    this.saveSession(updated);
    return updated;
  },

  async logout(): Promise<void> {
    try {
      await ApiClient.logout();
    } catch {
      // Always clear local session even if server session was already expired
    } finally {
      this.clear();
    }
  }
};

bindApiAuthHandlers({
  getToken: () => SessionService.getToken(),
  onUnauthorized: () => SessionService.clear()
});
