import { ApiRequestError } from "../../services/api";
import { SessionService } from "../../services/session";
import { SessionUser, UserRoleKey } from "../../types/session";
import { queueToast } from "../../utils/feedback";
import { RequestGuard } from "../../utils/request-guard";

interface RoleSwitchPageInternals {
  _sessionGuard?: RequestGuard;
  _displayNameDirty?: boolean;
}

Page({
  data: {
    user: null as SessionUser | null,
    displayNameInput: "",
    switching: false,
    savingProfile: false,
    loggingOut: false,
    roleError: "",
    profileError: "",
    profileSuccess: ""
  },

  ensureSessionGuard(): RequestGuard {
    const internals = this as unknown as RoleSwitchPageInternals;
    if (!internals._sessionGuard) {
      internals._sessionGuard = new RequestGuard();
    }
    return internals._sessionGuard;
  },

  onShow() {
    void this.loadSession();
  },

  onUnload() {
    const internals = this as unknown as RoleSwitchPageInternals;
    internals._sessionGuard?.invalidate();
  },

  async loadSession() {
    const guard = this.ensureSessionGuard();
    const token = guard.next();
    const internals = this as unknown as RoleSwitchPageInternals;

    // 保留用户已编辑但尚未保存的称呼草稿，避免异步 fresh 会话回包覆盖输入中的文本。
    const applyUser = (user: SessionUser) => {
      if (!guard.isCurrent(token)) {
        return;
      }
      if (internals._displayNameDirty) {
        this.setData({ user });
      } else {
        this.setData({
          user,
          displayNameInput: user.display_name
        });
      }
    };

    try {
      await SessionService.bootstrapAuthenticatedSession(
        (cached) => applyUser(cached.user),
        (fresh) => applyUser(fresh.user)
      );
    } catch {
      // Keep cached UI visible on transient network issues
    }
  },

  hasPendingAction(): boolean {
    return this.data.switching || this.data.savingProfile || this.data.loggingOut;
  },

  async onSelectRole(event: WechatMiniprogram.TouchEvent) {
    const targetRole = String(event.currentTarget.dataset.role || "") as UserRoleKey;
    const current = this.data.user;
    if (!targetRole || !current || targetRole === current.active_role || this.hasPendingAction()) {
      return;
    }

    this.setData({ switching: true, roleError: "" });
    try {
      const updated = await SessionService.switchActiveRole(targetRole);
      this.setData({ user: updated.user });

      queueToast(`已切换至${updated.user.active_role_label}`);
      wx.reLaunch({ url: "/pages/workspace/index" });
    } catch (error) {
      const message =
        error instanceof ApiRequestError ? error.message : "角色视角切换失败，请稍后重试";
      this.setData({ roleError: message });
    } finally {
      this.setData({ switching: false });
    }
  },

  onDisplayNameInput(event: WechatMiniprogram.Input) {
    (this as unknown as RoleSwitchPageInternals)._displayNameDirty = true;
    this.setData({
      displayNameInput: event.detail.value,
      profileError: "",
      profileSuccess: ""
    });
  },

  async onSaveProfile() {
    if (this.hasPendingAction()) {
      return;
    }
    const trimmed = this.data.displayNameInput.trim();
    if (!trimmed) {
      this.setData({ profileError: "请填写有效的展示称呼" });
      return;
    }

    this.setData({ savingProfile: true, profileError: "", profileSuccess: "" });
    try {
      const updated = await SessionService.updateProfile(trimmed);
      (this as unknown as RoleSwitchPageInternals)._displayNameDirty = false;
      this.setData({
        user: updated.user,
        displayNameInput: updated.user.display_name,
        profileSuccess: "称呼已通过内容安全检测并保存"
      });
    } catch (error) {
      const message =
        error instanceof ApiRequestError ? error.message : "保存失败，请稍后重试";
      this.setData({ profileError: message });
    } finally {
      this.setData({ savingProfile: false });
    }
  },

  async onLogout() {
    if (this.hasPendingAction()) {
      return;
    }
    this.setData({ loggingOut: true });
    try {
      await SessionService.logout();
      wx.reLaunch({ url: "/pages/login/index" });
    } finally {
      this.setData({ loggingOut: false });
    }
  }
});
