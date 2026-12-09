import { ApiClient, ApiRequestError } from "../../services/api";
import { FamilyMemberItem } from "../../types/family";
import { buildInvitationSharePayload } from "../../types/share";

Component({
  properties: {
    studentId: {
      type: Number,
      value: 0
    }
  },

  data: {
    loading: false,
    issuing: false,
    panelError: "",
    studentNickname: "",
    boundCount: 0,
    maxParents: 6,
    isPrimaryParent: false,
    members: [] as FamilyMemberItem[]
  },

  observers: {
    studentId: function (studentId: number) {
      if (studentId) {
        this.loadFamilyMembers(studentId);
      }
    }
  },

  lifetimes: {
    attached() {
      if (this.data.studentId) {
        this.loadFamilyMembers(this.data.studentId);
      }
    }
  },

  methods: {
    async loadFamilyMembers(studentId: number) {
      this.setData({ loading: true, panelError: "" });
      try {
        const res = await ApiClient.fetchFamilyMembers(studentId);
        this.setData({
          studentNickname: res.student_nickname,
          boundCount: res.bound_count,
          maxParents: res.max_parents,
          isPrimaryParent: res.is_primary_parent,
          members: res.members
        });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "加载家庭成员失败，请稍后重试";
        this.setData({ panelError: message });
      } finally {
        this.setData({ loading: false });
      }
    },

    async onGenerateFamilyInvite() {
      if (!this.data.studentId || this.data.issuing) {
        return;
      }
      this.setData({ issuing: true, panelError: "" });
      try {
        const { invitation } = await ApiClient.issueFamilyInvitation(this.data.studentId);
        this.triggerEvent("openshare", { payload: buildInvitationSharePayload(invitation) });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "生成家庭邀请卡片失败";
        this.setData({ panelError: message });
      } finally {
        this.setData({ issuing: false });
      }
    },

    onRemoveMember(event: WechatMiniprogram.TouchEvent) {
      const bindingId = Number(event.currentTarget.dataset.id || 0);
      const relation = String(event.currentTarget.dataset.relation || "该家人");
      if (!bindingId || !this.data.studentId) {
        return;
      }

      wx.showModal({
        title: "确认移除家庭成员",
        content: `确认移除「${relation}」的绑定权限吗？移除后对方将不再收到本学员的通知与日报。`,
        confirmText: "确认移除",
        confirmColor: "#C83E37",
        success: async (res) => {
          if (!res.confirm) {
            return;
          }
          try {
            await ApiClient.removeFamilyMember(this.data.studentId, bindingId);
            await this.loadFamilyMembers(this.data.studentId);
            wx.showToast({ title: "已移除家庭成员", icon: "none" });
          } catch (error) {
            const message =
              error instanceof ApiRequestError ? error.message : "移除失败，请稍后重试";
            this.setData({ panelError: message });
          }
        }
      });
    }
  }
});
