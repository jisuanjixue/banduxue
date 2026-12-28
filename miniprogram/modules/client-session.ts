// Deep headless Client Session module (zero wx.* globals; 100% Node-testable).
// Owns token/session persistence, ADR-0005 first-touch Guest Lead referral locking,
// invite-bind referral isolation, cached-then-fresh session bootstrap, 401 fallback,
// role-perspective switching, profile updates, and logout.

import { ApiRequestError } from "../services/http";
import { ReferralAttributionInput } from "../types/acquisition";
import { SessionPayload, UserRoleKey } from "../types/session";

export const TOKEN_STORAGE_KEY = "banduxue_auth_token";
export const SESSION_STORAGE_KEY = "banduxue_session_payload";
export const PENDING_REFERRAL_KEY = "banduxue_pending_referral";

// True-external Seam: local key-value storage (WeChat StorageSync in prod; in-memory Map in Node).
export interface ClientSessionStoragePort {
  get<T>(key: string): T | null;
  set<T>(key: string, value: T): void;
  remove(key: string): void;
}

// True-external Seam: WeChat login code acquisition (wx.login in prod; deterministic stub in Node).
export interface ClientSessionLoginPort {
  getLoginCode(): Promise<string>;
}

// True-external Seam: root navigation on unauthenticated / 401 fallback.
export interface ClientSessionNavPort {
  reLaunch(url: string): void;
}

// Remote-but-owned Seam: Rails 8 auth & session endpoints.
export interface ClientSessionBackendPort {
  loginWithWechatPhone(
    loginCode: string,
    phoneCode: string,
    referral?: ReferralAttributionInput | null,
    options?: { skipGuestLead?: boolean }
  ): Promise<SessionPayload>;
  loginWithPilotOpenid(
    loginCode: string,
    options?: {
      phoneNumber?: string;
      passcode?: string;
      invitationToken?: string;
      referral?: ReferralAttributionInput | null;
      skipGuestLead?: boolean;
    }
  ): Promise<SessionPayload>;
  fetchSession(): Promise<SessionPayload>;
  switchActiveRole(targetRole: UserRoleKey): Promise<SessionPayload>;
  updateProfile(displayName: string): Promise<SessionPayload>;
  logout(): Promise<unknown>;
}

export interface ClientSession {
  getToken(): string;
  getSession(): SessionPayload | null;
  saveSession(payload: SessionPayload): void;
  clear(): void;
  isAuthenticated(): boolean;
  getActiveRole(): UserRoleKey;
  extractReferralFromQuery(
    query?: Record<string, string | undefined> | null
  ): ReferralAttributionInput | null;
  getPendingReferral(): ReferralAttributionInput | null;
  clearPendingReferral(): void;
  captureReferralIfAbsent(input: ReferralAttributionInput | null): void;
  // Extracts referral attribution from launch/page query and locks it on first touch (ADR-0005).
  captureReferralFromQuery(
    query?: Record<string, string | undefined> | null
  ): ReferralAttributionInput | null;
  loginWithPhoneCode(
    phoneCode: string,
    explicitReferral?: ReferralAttributionInput | null,
    options?: { skipGuestLead?: boolean }
  ): Promise<SessionPayload>;
  loginWithPilotOpenid(options?: {
    phoneNumber?: string;
    passcode?: string;
    invitationToken?: string;
    explicitReferral?: ReferralAttributionInput | null;
    skipGuestLead?: boolean;
  }): Promise<SessionPayload>;
  bootstrapAuthenticatedSession(
    onCached: (session: SessionPayload) => void,
    onFresh: (session: SessionPayload) => void,
    options?: { allowGuestLanding?: boolean }
  ): Promise<SessionPayload | null>;
  switchActiveRole(targetRole: UserRoleKey): Promise<SessionPayload>;
  updateProfile(displayName: string): Promise<SessionPayload>;
  logout(): Promise<void>;
}

export interface ClientSessionOptions {
  loginPageUrl?: string;
}

const DEFAULT_LOGIN_PAGE_URL = "/pages/login/index";

function hasReferralSignal(input: ReferralAttributionInput | null): boolean {
  if (!input) {
    return false;
  }
  return Boolean(
    input.referral_code ||
      input.scene ||
      (input.referrer_parent_id && input.referrer_student_id)
  );
}

export function createClientSession(
  ports: {
    storage: ClientSessionStoragePort;
    login: ClientSessionLoginPort;
    nav: ClientSessionNavPort;
    backend: ClientSessionBackendPort;
  },
  options?: ClientSessionOptions
): ClientSession {
  const loginPageUrl = options?.loginPageUrl || DEFAULT_LOGIN_PAGE_URL;

  function getToken(): string {
    const raw = ports.storage.get<string>(TOKEN_STORAGE_KEY);
    return typeof raw === "string" ? raw : "";
  }

  function getSession(): SessionPayload | null {
    const raw = ports.storage.get<SessionPayload>(SESSION_STORAGE_KEY);
    return raw && typeof raw === "object" ? raw : null;
  }

  function saveSession(payload: SessionPayload): void {
    if (payload.token) {
      ports.storage.set(TOKEN_STORAGE_KEY, payload.token);
    }
    const existingToken = payload.token || getToken();
    ports.storage.set(SESSION_STORAGE_KEY, {
      ...payload,
      token: existingToken
    });
  }

  function clear(): void {
    ports.storage.remove(TOKEN_STORAGE_KEY);
    ports.storage.remove(SESSION_STORAGE_KEY);
    ports.storage.remove(PENDING_REFERRAL_KEY);
  }

  function isAuthenticated(): boolean {
    return Boolean(getToken() && getSession());
  }

  function getActiveRole(): UserRoleKey {
    const session = getSession();
    return session ? session.user.active_role : "guest";
  }

  function extractReferralFromQuery(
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
  }

  function getPendingReferral(): ReferralAttributionInput | null {
    const raw = ports.storage.get<ReferralAttributionInput>(PENDING_REFERRAL_KEY);
    return raw && typeof raw === "object" ? raw : null;
  }

  function clearPendingReferral(): void {
    ports.storage.remove(PENDING_REFERRAL_KEY);
  }

  // Locks the FIRST valid referral launch parameter locally until authenticated so
  // subsequent taps without query params still preserve referrer attribution (ADR-0005).
  function captureReferralIfAbsent(input: ReferralAttributionInput | null): void {
    if (!hasReferralSignal(input) || getPendingReferral()) {
      return;
    }
    ports.storage.set(PENDING_REFERRAL_KEY, input!);
  }

  function captureReferralFromQuery(
    query?: Record<string, string | undefined> | null
  ): ReferralAttributionInput | null {
    const referral = extractReferralFromQuery(query);
    if (referral) {
      captureReferralIfAbsent(referral);
    }
    return referral;
  }

  async function loginWithPhoneCode(
    phoneCode: string,
    explicitReferral?: ReferralAttributionInput | null,
    loginOptions?: { skipGuestLead?: boolean }
  ): Promise<SessionPayload> {
    // Family invite-bind flows are never Guest Lead referrals: purge any lingering referral
    // BEFORE contacting the server so cross-account attribution leakage cannot happen.
    if (loginOptions?.skipGuestLead) {
      clearPendingReferral();
    }

    const loginCode = await ports.login.getLoginCode();
    const referral = loginOptions?.skipGuestLead
      ? null
      : explicitReferral || getPendingReferral();
    const session = await ports.backend.loginWithWechatPhone(
      loginCode,
      phoneCode,
      referral,
      loginOptions
    );
    saveSession(session);
    // Clear local pending referral once server has processed/locked attribution.
    clearPendingReferral();
    return session;
  }

  async function loginWithPilotOpenid(pilotOptions?: {
    phoneNumber?: string;
    passcode?: string;
    invitationToken?: string;
    explicitReferral?: ReferralAttributionInput | null;
    skipGuestLead?: boolean;
  }): Promise<SessionPayload> {
    if (pilotOptions?.skipGuestLead) {
      clearPendingReferral();
    }

    const loginCode = await ports.login.getLoginCode();
    const referral = pilotOptions?.skipGuestLead
      ? null
      : pilotOptions?.explicitReferral || getPendingReferral();
    const session = await ports.backend.loginWithPilotOpenid(loginCode, {
      phoneNumber: pilotOptions?.phoneNumber,
      passcode: pilotOptions?.passcode,
      invitationToken: pilotOptions?.invitationToken,
      referral,
      skipGuestLead: pilotOptions?.skipGuestLead
    });
    saveSession(session);
    clearPendingReferral();
    return session;
  }

  async function bootstrapAuthenticatedSession(
    onCached: (session: SessionPayload) => void,
    onFresh: (session: SessionPayload) => void,
    bootstrapOptions: { allowGuestLanding?: boolean } = {}
  ): Promise<SessionPayload | null> {
    const cached = getSession();
    if (!cached) {
      if (!bootstrapOptions.allowGuestLanding) {
        ports.nav.reLaunch(loginPageUrl);
      }
      return null;
    }

    onCached(cached);

    try {
      const fresh = await ports.backend.fetchSession();
      saveSession(fresh);
      onFresh(fresh);
      return fresh;
    } catch (error) {
      if (error instanceof ApiRequestError && error.statusCode === 401) {
        if (!bootstrapOptions.allowGuestLanding) {
          ports.nav.reLaunch(loginPageUrl);
        }
        return null;
      }
      throw error;
    }
  }

  async function switchActiveRole(targetRole: UserRoleKey): Promise<SessionPayload> {
    const updated = await ports.backend.switchActiveRole(targetRole);
    saveSession(updated);
    return updated;
  }

  async function updateProfile(displayName: string): Promise<SessionPayload> {
    const updated = await ports.backend.updateProfile(displayName);
    saveSession(updated);
    return updated;
  }

  async function logout(): Promise<void> {
    try {
      await ports.backend.logout();
    } catch {
      // Always clear local session even if server session was already expired.
    } finally {
      clear();
    }
  }

  return {
    getToken,
    getSession,
    saveSession,
    clear,
    isAuthenticated,
    getActiveRole,
    extractReferralFromQuery,
    getPendingReferral,
    clearPendingReferral,
    captureReferralIfAbsent,
    captureReferralFromQuery,
    loginWithPhoneCode,
    loginWithPilotOpenid,
    bootstrapAuthenticatedSession,
    switchActiveRole,
    updateProfile,
    logout
  };
}
