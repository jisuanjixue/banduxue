import { ApiClient } from "../../services/api";
import {
  ManagerGuestLeadItem,
  ManagerGuestLeadsSummary
} from "../../types/acquisition";
import { previewSinglePhoto } from "../../utils/mistakes";
import { formatApiError, getComponentAsyncController } from "../../utils/request-guard";

type ReferralFilterKey = "all" | "referred" | "organic";

const REFERRAL_FILTERS: Array<{ key: ReferralFilterKey; label: string }> = [
  { key: "all", label: "全部线索" },
  { key: "referred", label: "老家长推荐" },
  { key: "organic", label: "自然到访" }
];

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    activeSection: "passes" as "passes" | "leads",
    loading: false,
    errorMessage: "",
    filterOptions: REFERRAL_FILTERS,
    referralFilter: "all" as ReferralFilterKey,
    summary: {
      total_leads_count: 0,
      diagnosed_leads_count: 0,
      referred_leads_count: 0,
      quota_exhausted_count: 0
    } as ManagerGuestLeadsSummary,
    leads: [] as ManagerGuestLeadItem[]
  },

  lifetimes: {
    attached() {
      this.loadLeads();
    },
    detached() {
      getComponentAsyncController(this).dispose();
    }
  },

  observers: {
    refreshNonce(val: number) {
      if (val > 0) {
        this.loadLeads();
      }
    }
  },

  methods: {
    contextKey(): string {
      return `manager-leads:${this.data.referralFilter}`;
    },

    async loadLeads() {
      const filter = this.data.referralFilter;
      await getComponentAsyncController(this).run({
        getContextKey: () => this.contextKey(),
        onStart: () => this.setData({ loading: true, errorMessage: "" }),
        task: () => ApiClient.fetchManagerGuestLeads({ referral_type: filter }),
        onSuccess: (payload) => {
          this.setData({
            summary: payload.summary,
            leads: payload.guest_leads || []
          });
        },
        onError: (error) => {
          this.setData({ errorMessage: formatApiError(error, "加载潜客手机号诊断线索失败") });
        },
        onFinally: () => this.setData({ loading: false })
      });
    },

    onSwitchSection(event: WechatMiniprogram.TouchEvent) {
      const section = String(event.currentTarget.dataset.section || "");
      if (section === "passes" || section === "leads") {
        this.setData({ activeSection: section });
      }
    },

    onRefreshLeads() {
      this.loadLeads();
    },

    onSelectFilter(event: WechatMiniprogram.BaseEvent) {
      const key = String(event.currentTarget.dataset.key || "all") as ReferralFilterKey;
      if (key === this.data.referralFilter) {
        return;
      }
      this.setData({ referralFilter: key });
      this.loadLeads();
    },

    onCallLead(event: WechatMiniprogram.BaseEvent) {
      const phone = String(event.currentTarget.dataset.phone || "");
      if (!phone) {
        return;
      }
      wx.makePhoneCall({ phoneNumber: phone });
    },

    onPreviewDiagnosisPhoto(event: WechatMiniprogram.BaseEvent) {
      previewSinglePhoto(String(event.currentTarget.dataset.url || ""));
    }
  }
});
