import { ApiClient, ApiRequestError } from "../../services/api";
import {
  ParentReferralItem,
  ParentReferralShareCard,
  ParentReferralsSummary
} from "../../types/acquisition";
import { FamilyMemberItem } from "../../types/family";
import {
  buildInvitationSharePayload,
  buildTrialPassReferralSharePayload
} from "../../types/share";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

const EMPTY_REFERRAL_SUMMARY: ParentReferralsSummary = {
  total_count: 0,
  issued_count: 0,
  redeemed_count: 0,
  converted_count: 0,
  total_reward_days: 0,
  total_reward_points: 0
};

Component({
  properties: {
    studentId: {
      type: Number,
      value: 0
    },
    refreshNonce: {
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
    members: [] as FamilyMemberItem[],
    // Lower half: TrialPass referral share card & masked progress tracker
    referralLoading: false,
    referralError: "",
    canShareReferral: false,
    referralShareCard: null as ParentReferralShareCard | null,
    referralSummary: EMPTY_REFERRAL_SUMMARY,
    referrals: [] as ParentReferralItem[]
  },

  observers: {
    "studentId, refreshNonce"(studentId: number) {
      if (studentId) {
        this.loadFamilyMembers(studentId);
        this.loadReferrals(studentId);
      }
    }
  },

  lifetimes: {
    attached() {
      if (this.data.studentId) {
        this.loadFamilyMembers(this.data.studentId);
        this.loadReferrals(this.data.studentId);
      }
    },
    detached() {
      getComponentAsyncController(this, "_familyController").dispose();
      getComponentAsyncController(this, "_referralController").dispose();
    }
  },

  methods: {
    async loadFamilyMembers(studentId: number) {
      await getComponentAsyncController(this, "_familyController").run({
        getContextKey: () => `family:${this.data.studentId}`,
        onStart: () => this.setData({ loading: true, panelError: "" }),
        task: () => ApiClient.fetchFamilyMembers(studentId),
        onSuccess: (res) => {
          this.setData({
            studentNickname: res.student_nickname,
            boundCount: res.bound_count,
            maxParents: res.max_parents,
            isPrimaryParent: res.is_primary_parent,
            members: res.members
          });
        },
        onError: (error) => {
          this.setData({
            panelError: formatApiError(error, "加载家庭成员失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ loading: false })
      });
    },

    async loadReferrals(studentId: number) {
      await getComponentAsyncController(this, "_referralController").run({
        getContextKey: () => `referrals:${this.data.studentId}`,
        onStart: () => this.setData({ referralLoading: true, referralError: "" }),
        task: () => ApiClient.fetchParentReferrals(studentId),
        onSuccess: (res) => {
          this.setData({
            canShareReferral: res.can_share,
            referralShareCard: res.share_card,
            referralSummary: res.summary || EMPTY_REFERRAL_SUMMARY,
            referrals: res.referrals || []
          });
        },
        onError: (error) => {
          this.setData({
            referralError: formatApiError(error, "加载转介绍记录失败，请稍后重试")
          });
        },
        onFinally: () => this.setData({ referralLoading: false })
      });
    },

    onShareTrialPassInvite() {
      const card = this.data.referralShareCard;
      if (!this.data.canShareReferral || !card) {
        wx.showToast({ title: "仅在托学员支持发起好朋友试托邀请", icon: "none" });
        return;
      }
      this.triggerEvent("openshare", {
        payload: buildTrialPassReferralSharePayload(card)
      });
    },

    onOpenReferralPoster() {
      this.triggerEvent("openposter", {
        theme: "growth_report"
      });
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
