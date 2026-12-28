// Environment configuration for the WeChat Native Mini Program.
// Mock phone login is strictly gated to WeChat DevTools `develop` builds and
// never enabled in `trial` or `release` builds.
export interface AppEnvConfig {
  apiBaseUrl: string;
  enableDevMockLogin: boolean;
  // ADR-0012: Personal-entity Experience Version login via wx.login() OpenID
  // (flip to true only when deploying a personal Mini Program without getPhoneNumber).
  enablePilotOpenidLogin: boolean;
}

function detectIsDevelopBuild(): boolean {
  try {
    const info = wx.getAccountInfoSync();
    return info?.miniProgram?.envVersion === "develop";
  } catch {
    return false;
  }
}

export const ENV_CONFIG: AppEnvConfig = {
  apiBaseUrl: "http://127.0.0.1:3000/api/v1",
  enableDevMockLogin: detectIsDevelopBuild(),
  enablePilotOpenidLogin: false
};
