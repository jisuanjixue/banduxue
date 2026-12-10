import { ApiClient } from "../../services/api";
import { ReadonlyExpiredNotice } from "../../types/daily-report";
import { MistakeRecordItem, MistakeSummary } from "../../types/mistake";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";

const SUBJECT_OPTIONS = [
  { key: "", label: "全部" },
  { key: "数学", label: "数学" },
  { key: "语文", label: "语文" },
  { key: "英语", label: "英语" }
];

const STATUS_OPTIONS = [
  { key: "", label: "全部状态" },
  { key: "pending_correction", label: "待订正" },
  { key: "corrected_on_site", label: "当场已订正" },
  { key: "mastered", label: "巩固已通关" }
];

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
    errorMessage: "",
    studentNickname: "",
    studentGrade: 0,
    readonlyExpiredNotice: null as ReadonlyExpiredNotice | null,
    summary: {
      total_count: 0,
      pending_count: 0,
      corrected_count: 0,
      mastered_count: 0
    } as MistakeSummary,
    subjectOptions: SUBJECT_OPTIONS,
    statusOptions: STATUS_OPTIONS,
    selectedSubject: "",
    selectedStatus: "",
    selectedTag: "",
    availableTags: [] as string[],
    mistakes: [] as MistakeRecordItem[]
  },

  observers: {
    "studentId, refreshNonce"(studentId: number) {
      if (studentId > 0) {
        const self = this as unknown as { _lastStudentId?: number };
        if (self._lastStudentId !== studentId) {
          self._lastStudentId = studentId;
          this.setData({ selectedSubject: "", selectedStatus: "", selectedTag: "" });
        }
        this.loadMistakes();
      }
    }
  },

  lifetimes: {
    detached() {
      getComponentRequestGuard(this).invalidate();
    }
  },

  methods: {
    async loadMistakes() {
      const studentId = this.properties.studentId;
      if (!studentId) {
        return;
      }

      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ loading: true, errorMessage: "" });

      try {
        const payload = await ApiClient.fetchParentStudentMistakes(studentId, {
          subject: this.data.selectedSubject || undefined,
          status: this.data.selectedStatus || undefined,
          knowledge_tag: this.data.selectedTag || undefined
        });
        if (!guard.isCurrent(token) || this.properties.studentId !== studentId) {
          return;
        }
        this.setData({
          studentNickname: payload.student.nickname,
          studentGrade: payload.student.grade,
          readonlyExpiredNotice: payload.readonly_expired_notice,
          summary: payload.summary,
          availableTags: payload.available_tags || [],
          mistakes: payload.mistakes || []
        });
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载个人错题档案失败，请稍后重试")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    onSelectSubject(event: WechatMiniprogram.BaseEvent) {
      const next = String(event.currentTarget.dataset.key || "");
      if (next === this.data.selectedSubject) {
        return;
      }
      this.setData({ selectedSubject: next });
      this.loadMistakes();
    },

    onSelectStatus(event: WechatMiniprogram.BaseEvent) {
      const next = String(event.currentTarget.dataset.key || "");
      if (next === this.data.selectedStatus) {
        return;
      }
      this.setData({ selectedStatus: next });
      this.loadMistakes();
    },

    onSelectTag(event: WechatMiniprogram.BaseEvent) {
      const next = String(event.currentTarget.dataset.tag || "");
      const toggled = next === this.data.selectedTag ? "" : next;
      this.setData({ selectedTag: toggled });
      this.loadMistakes();
    },

    onPreviewPhoto(event: WechatMiniprogram.BaseEvent) {
      const url = String(event.currentTarget.dataset.url || "");
      if (!url) {
        return;
      }
      wx.previewImage({ current: url, urls: [url] });
    },

    onCallCampus() {
      const phone = this.data.readonlyExpiredNotice?.contact_phone;
      if (!phone) {
        return;
      }
      wx.makePhoneCall({ phoneNumber: phone });
    }
  }
});
