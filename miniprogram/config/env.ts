// Environment configuration for the WeChat Native Mini Program.
// Keep API_BASE_URL pointing to your ICP-filed HTTPS domain in production.
export interface AppEnvConfig {
  apiBaseUrl: string;
  enableDevMockLogin: boolean;
}

export const ENV_CONFIG: AppEnvConfig = {
  apiBaseUrl: "http://127.0.0.1:3000/api/v1",
  // Enabled only for local WeChat DevTools testing against Rails FakeWechatAdapter
  // before official business-license WeChat phone auth credentials are bound.
  enableDevMockLogin: true
};
