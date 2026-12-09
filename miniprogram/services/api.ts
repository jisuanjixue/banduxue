import { ENV_CONFIG } from "../config/env";
import { ApiErrorPayload, SessionPayload, UserRoleKey, WorkspacePayload } from "../types/session";
import { AuthStore } from "./auth-store";

export class ApiRequestError extends Error {
  readonly statusCode: number;
  readonly code: string;

  constructor(statusCode: number, code: string, message: string) {
    super(message);
    this.statusCode = statusCode;
    this.code = code;
  }
}

interface RequestOptions {
  method: "GET" | "POST" | "PUT" | "DELETE";
  path: string;
  data?: Record<string, unknown>;
  requiresAuth?: boolean;
  overrideMethod?: "PATCH";
}

function requestJson<T>(options: RequestOptions): Promise<T> {
  const { method, path, data, requiresAuth = true, overrideMethod } = options;
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
    Accept: "application/json"
  };

  if (overrideMethod) {
    // WeChat wx.request does not universally support PATCH across older base libs,
    // so Rails Rack::MethodOverride via X-Http-Method-Override guarantees compatibility.
    headers["X-Http-Method-Override"] = overrideMethod;
  }

  if (requiresAuth) {
    const token = AuthStore.getToken();
    if (token) {
      headers.Authorization = `Bearer ${token}`;
    }
  }

  return new Promise<T>((resolve, reject) => {
    wx.request({
      url: `${ENV_CONFIG.apiBaseUrl}${path}`,
      method,
      header: headers,
      data: data || {},
      success: (res) => {
        if (res.statusCode >= 200 && res.statusCode < 300) {
          resolve(res.data as T);
          return;
        }

        const errBody = (res.data || {}) as Partial<ApiErrorPayload>;
        if (res.statusCode === 401 && requiresAuth) {
          AuthStore.clear();
        }
        reject(
          new ApiRequestError(
            res.statusCode,
            errBody.code || "request_failed",
            errBody.message || "服务暂不可用，请稍后重试"
          )
        );
      },
      fail: (err) => {
        reject(
          new ApiRequestError(0, "network_error", err.errMsg || "网络连接失败，请检查服务端是否已启动")
        );
      }
    });
  });
}

export const ApiClient = {
  loginWithWechatPhone(loginCode: string, phoneCode: string): Promise<SessionPayload> {
    return requestJson<SessionPayload>({
      method: "POST",
      path: "/auth/wechat_phone_login",
      data: { login_code: loginCode, phone_code: phoneCode },
      requiresAuth: false
    });
  },

  fetchSession(): Promise<SessionPayload> {
    return requestJson<SessionPayload>({
      method: "GET",
      path: "/session"
    });
  },

  switchActiveRole(activeRole: UserRoleKey): Promise<SessionPayload> {
    return requestJson<SessionPayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: "/session/active_role",
      data: { active_role: activeRole }
    });
  },

  updateProfile(displayName: string): Promise<SessionPayload> {
    return requestJson<SessionPayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: "/session/profile",
      data: { display_name: displayName }
    });
  },

  logout(): Promise<{ status: string }> {
    return requestJson<{ status: string }>({
      method: "DELETE",
      path: "/session"
    });
  },

  fetchWorkspace(role: UserRoleKey): Promise<WorkspacePayload> {
    return requestJson<WorkspacePayload>({
      method: "GET",
      path: `/${role}/workspace`
    });
  }
};
