import { ApiClient, ApiRequestError } from "./api";
import { AuthStore } from "./auth-store";
import { SessionPayload } from "../types/session";

// Shared authenticated session bootstrap used across workspace and role-switch pages:
// renders cached state immediately, then reconciles with Rails GET /api/v1/session.
export async function loadAuthenticatedSession(
  onCached: (session: SessionPayload) => void,
  onFresh: (session: SessionPayload) => void
): Promise<SessionPayload | null> {
  const cached = AuthStore.getSession();
  if (!cached) {
    wx.reLaunch({ url: "/pages/login/index" });
    return null;
  }

  onCached(cached);

  try {
    const fresh = await ApiClient.fetchSession();
    AuthStore.saveSession(fresh);
    onFresh(fresh);
    return fresh;
  } catch (error) {
    if (error instanceof ApiRequestError && error.statusCode === 401) {
      wx.reLaunch({ url: "/pages/login/index" });
      return null;
    }
    throw error;
  }
}
