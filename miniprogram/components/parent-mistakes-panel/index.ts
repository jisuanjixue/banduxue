import { ApiClient } from "../../services/api";
import { ReadonlyExpiredNotice } from "../../types/daily-report";
import { MistakeRecordItem, MistakeSummary } from "../../types/mistake";
import {
  MISTAKE_STATUS_FILTER_OPTIONS,
  MISTAKE_SUBJECT_FILTER_OPTIONS,
  previewSinglePhoto
} from "../../utils/mistakes";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";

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
    subjectOptions: MISTAKE_SUBJECT_FILTER_OPTIONS,
    statusOptions: MISTAKE_STATUS_FILTER_OPTIONS,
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
      previewSinglePhoto(String(event.currentTarget.dataset.url || ""));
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
