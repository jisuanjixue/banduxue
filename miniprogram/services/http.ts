import { ENV_CONFIG } from "../config/env";
import { ApiErrorPayload } from "../types/session";

export interface ApiAuthHandlers {
  getToken: () => string;
  onUnauthorized: () => void;
}

let authHandlers: ApiAuthHandlers = {
  getToken: () => "",
  onUnauthorized: () => {}
};

// Allows SessionService to wire token injection & 401 cleanup without circular imports.
export function bindApiAuthHandlers(handlers: ApiAuthHandlers): void {
  authHandlers = handlers;
}

export class ApiRequestError extends Error {
  readonly statusCode: number;
  readonly code: string;

  constructor(statusCode: number, code: string, message: string) {
    super(message);
    this.statusCode = statusCode;
    this.code = code;
  }
}

export interface RequestOptions {
  method: "GET" | "POST" | "PUT" | "DELETE";
  path: string;
  data?: Record<string, unknown>;
  requiresAuth?: boolean;
  overrideMethod?: "PATCH";
}

export function requestJson<T>(options: RequestOptions): Promise<T> {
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
    const token = authHandlers.getToken();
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
          authHandlers.onUnauthorized();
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

export interface UploadOptions {
  path: string;
  filePath: string;
  name?: string;
  formData?: Record<string, string>;
  timeoutMs?: number;
}

export function uploadFileJson<T>(options: UploadOptions): Promise<T> {
  const { path, filePath, name = "file", formData = {}, timeoutMs = 25000 } = options;
  const headers: Record<string, string> = {
    Accept: "application/json"
  };
  const token = authHandlers.getToken();
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }

  return new Promise<T>((resolve, reject) => {
    wx.uploadFile({
      url: `${ENV_CONFIG.apiBaseUrl}${path}`,
      filePath,
      name,
      header: headers,
      formData,
      timeout: timeoutMs,
      success: (res) => {
        let parsed: unknown = {};
        try {
          parsed = res.data ? JSON.parse(res.data) : {};
        } catch (_err) {
          parsed = {};
        }

        if (res.statusCode >= 200 && res.statusCode < 300) {
          resolve(parsed as T);
          return;
        }

        const errBody = (parsed || {}) as Partial<ApiErrorPayload>;
        if (res.statusCode === 401) {
          authHandlers.onUnauthorized();
        }
        reject(
          new ApiRequestError(
            res.statusCode,
            errBody.code || "upload_failed",
            errBody.message || "图片上传或识别失败，请稍后重试"
          )
        );
      },
      fail: (err) => {
        reject(
          new ApiRequestError(0, "network_error", err.errMsg || "图片上传网络异常，请改用手动快捷录入")
        );
      }
    });
  });
}

export function buildQueryString(params: Record<string, unknown>): string {
  const parts: string[] = [];
  Object.keys(params).forEach((key) => {
    const val = params[key];
    if (val !== undefined && val !== null && val !== "") {
      parts.push(`${encodeURIComponent(key)}=${encodeURIComponent(String(val))}`);
    }
  });
  return parts.length > 0 ? `?${parts.join("&")}` : "";
}
