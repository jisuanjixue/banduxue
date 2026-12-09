import { SessionPayload, UserRoleKey } from "../types/session";

const TOKEN_STORAGE_KEY = "banduxue_auth_token";
const SESSION_STORAGE_KEY = "banduxue_session_payload";

export class AuthStore {
  static getToken(): string {
    return (wx.getStorageSync(TOKEN_STORAGE_KEY) as string) || "";
  }

  static getSession(): SessionPayload | null {
    const raw = wx.getStorageSync(SESSION_STORAGE_KEY) as SessionPayload | "";
    return raw ? raw : null;
  }

  static saveSession(payload: SessionPayload): void {
    if (payload.token) {
      wx.setStorageSync(TOKEN_STORAGE_KEY, payload.token);
    }
    const existingToken = payload.token || this.getToken();
    wx.setStorageSync(SESSION_STORAGE_KEY, {
      ...payload,
      token: existingToken
    });
  }

  static clear(): void {
    wx.removeStorageSync(TOKEN_STORAGE_KEY);
    wx.removeStorageSync(SESSION_STORAGE_KEY);
  }

  static isAuthenticated(): boolean {
    return Boolean(this.getToken() && this.getSession());
  }

  static getActiveRole(): UserRoleKey {
    const session = this.getSession();
    return session ? session.user.active_role : "guest";
  }
}
