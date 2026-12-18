import { ApiRequestError } from "../../services/api";
import { SessionService } from "../../services/session";
import { SessionUser, UserRoleKey } from "../../types/session";
import { queueToast } from "../../utils/feedback";

Page({
  data: {
    user: null as SessionUser | null,
    displayNameInput: "",
    switching: false,
    savingProfile: false,
    roleError: "",
    profileError: "",
    profileSuccess: ""
  },

  onShow() {
    this.loadSession();
  },

  async loadSession() {
    try {
      await SessionService.bootstrapAuthenticatedSession(
        (cached) => {
          this.setData({
            user: cached.user,
            displayNameInput: cached.user.display_name
          });
        },
        (fresh) => {
          this.setData({
            user: fresh.user,
            displayNameInput: fresh.user.display_name
          });
        }
      );
    } catch {
      // Keep cached UI visible on transient network issues
    }
  },

  async onSelectRole(event: WechatMiniprogram.TouchEvent) {
    const targetRole = String(event.currentTarget.dataset.role || "") as UserRoleKey;
    const current = this.data.user;
    if (!targetRole || !current || targetRole === current.active_role || this.data.switching) {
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
    this.setData({
      displayNameInput: event.detail.value,
      profileError: "",
      profileSuccess: ""
    });
  },

  async onSaveProfile() {
    const trimmed = this.data.displayNameInput.trim();
    if (!trimmed) {
      this.setData({ profileError: "请填写有效的展示称呼" });
      return;
    }

    this.setData({ savingProfile: true, profileError: "", profileSuccess: "" });
    try {
      const updated = await SessionService.updateProfile(trimmed);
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
    await SessionService.logout();
    wx.reLaunch({ url: "/pages/login/index" });
  }
});
