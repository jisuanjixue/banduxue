import { ApiClient, ApiRequestError } from "../../services/api";
import { formatApiError, getComponentRequestGuard } from "../../utils/request-guard";
import {
  HomeworkDraftItem,
  HomeworkItemRecord,
  HomeworkSchoolClassSummary,
  SyncedStudentBrief,
  TutorSchoolHomeworkPayload
} from "../../types/homework";
import { formatIsoDate } from "../../utils/date";
import {
  CUSTOM_ESTIMATE_PRESETS,
  DEFAULT_SUBJECT_PRESETS,
  subjectBadgeClass
} from "../../utils/homework";

interface HomeworkRowView extends HomeworkItemRecord {
  subjectTagClass: string;
}

const MINUTE_PRESETS = CUSTOM_ESTIMATE_PRESETS;

let draftCounter = 0;
function nextDraftId(): string {
  draftCounter += 1;
  return `draft_${Date.now()}_${draftCounter}`;
}

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

  data: {
    activeSection: "class" as "class" | "student",
    homeworkDate: formatIsoDate(new Date()),
    schoolClasses: [] as HomeworkSchoolClassSummary[],
    schoolClassLabels: [] as string[],
    selectedClassIndex: 0,
    selectedClassLabel: "请选择日校班级",
    selectedClass: null as HomeworkSchoolClassSummary | null,
    syncedCount: 0,
    syncedStudents: [] as SyncedStudentBrief[],
    items: [] as HomeworkRowView[],
    subjectPresets: DEFAULT_SUBJECT_PRESETS,
    minutePresets: MINUTE_PRESETS,
    loading: false,
    parsingPhoto: false,
    submitting: false,
    showManualForm: false,
    manualSubject: "数学",
    manualTitle: "",
    manualMinutes: 20,
    manualError: "",
    draftItems: [] as HomeworkDraftItem[],
    draftSourceMediaAssetId: null as number | null,
    draftError: "",
    aiFallbackMessage: "",
    noticeMessage: "",
    errorMessage: "",
    studentBoardSyncNonce: 0
  },

  lifetimes: {
    attached() {
      this.loadHomeworkList();
    }
  },

  observers: {
    refreshNonce(val: number) {
      if (val > 0) {
        this.loadHomeworkList(this.data.selectedClass?.id);
        this.setData({ studentBoardSyncNonce: this.data.studentBoardSyncNonce + 1 });
      }
    }
  },

  methods: {
    async loadHomeworkList(schoolClassId?: number) {
      const guard = getComponentRequestGuard(this);
      const token = guard.next();
      this.setData({ loading: true, errorMessage: "" });
      try {
        const payload = await ApiClient.fetchTutorSchoolHomeworkLists({
          school_class_id: schoolClassId,
          date: this.data.homeworkDate
        });
        if (!guard.isCurrent(token)) {
          return;
        }
        this.applyPayload(payload);
      } catch (error) {
        if (!guard.isCurrent(token)) {
          return;
        }
        this.setData({
          errorMessage: formatApiError(error, "加载学校作业清单失败")
        });
      } finally {
        if (guard.isCurrent(token)) {
          this.setData({ loading: false });
        }
      }
    },

    applyPayload(payload: TutorSchoolHomeworkPayload) {
      const classes = payload.school_classes || [];
      const selected = payload.selected_school_class || null;
      const selectedIdx = selected ? Math.max(0, classes.findIndex((c) => c.id === selected.id)) : 0;
      const labels = classes.map(
        (c) => `${c.full_name}（${c.synced_in_care_students_count}位在托）`
      );
      const rawItems = payload.homework_list?.items || [];
      const decorated: HomeworkRowView[] = rawItems.map((item) => ({
        ...item,
        subjectTagClass: subjectBadgeClass(item.subject)
      }));

      this.setData({
        homeworkDate: payload.homework_date,
        schoolClasses: classes,
        schoolClassLabels: labels,
        selectedClassIndex: selectedIdx,
        selectedClassLabel: selected ? labels[selectedIdx] || selected.full_name : "暂无可用日校班级",
        selectedClass: selected,
        syncedCount: payload.synced_in_care_students_count || 0,
        syncedStudents: payload.synced_students || [],
        items: decorated,
        subjectPresets:
          payload.subject_presets && payload.subject_presets.length > 0
            ? payload.subject_presets
            : DEFAULT_SUBJECT_PRESETS
      });
    },

    onSwitchSection(event: WechatMiniprogram.TouchEvent) {
      const section = String(event.currentTarget.dataset.section || "");
      if (section === "class" || section === "student") {
        this.setData({ activeSection: section });
      }
    },

    onSchoolClassChange(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      if (this.data.parsingPhoto || this.data.submitting) {
        return;
      }
      const idx = Number(event.detail?.value || 0);
      const target = this.data.schoolClasses[idx];
      if (!target) {
        return;
      }
      this.setData({
        draftItems: [],
        draftSourceMediaAssetId: null,
        draftError: "",
        aiFallbackMessage: "",
        noticeMessage: "",
        manualError: ""
      });
      this.loadHomeworkList(target.id);
    },

    onToggleManualForm() {
      const next = !this.data.showManualForm;
      this.setData({
        showManualForm: next,
        manualError: "",
        noticeMessage: ""
      });
    },

    onManualSubjectSelect(event: WechatMiniprogram.BaseEvent) {
      const subject = String(event.currentTarget.dataset.subject || "数学");
      this.setData({ manualSubject: subject, manualError: "" });
    },

    onManualTitleInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      this.setData({ manualTitle: event.detail?.value || "", manualError: "" });
    },

    onManualMinutesSelect(event: WechatMiniprogram.BaseEvent) {
      const minutes = Number(event.currentTarget.dataset.minutes || 20);
      this.setData({ manualMinutes: minutes });
    },

    async onSubmitManualItem() {
      const selected = this.data.selectedClass;
      if (!selected) {
        return;
      }

      const title = this.data.manualTitle.trim();
      if (!title) {
        this.setData({ manualError: "请先输入具体作业内容" });
        return;
      }

      this.setData({ submitting: true, manualError: "", errorMessage: "", noticeMessage: "" });
      try {
        const payload = await ApiClient.addSchoolHomeworkItem({
          school_class_id: selected.id,
          homework_date: this.data.homeworkDate,
          subject: this.data.manualSubject,
          title,
          estimated_minutes: this.data.manualMinutes
        });
        this.applyPayload(payload);
        this.setData({
          manualTitle: "",
          showManualForm: false,
          aiFallbackMessage: "",
          studentBoardSyncNonce: this.data.studentBoardSyncNonce + 1,
          noticeMessage: `已添加【${this.data.manualSubject}】作业，并自动同步给同班 ${payload.synced_in_care_students_count} 位在托学员。`
        });
      } catch (error) {
        this.setData({
          manualError: error instanceof ApiRequestError ? error.message : "保存作业条目失败，请重试"
        });
      } finally {
        this.setData({ submitting: false });
      }
    },

    onPickAndParsePhoto() {
      const selected = this.data.selectedClass;
      if (!selected || this.data.parsingPhoto) {
        return;
      }

      wx.chooseMedia({
        count: 1,
        mediaType: ["image"],
        sourceType: ["camera", "album"],
        sizeType: ["compressed"],
        success: (res) => {
          const tempFilePath = res.tempFiles?.[0]?.tempFilePath;
          if (!tempFilePath) {
            return;
          }
          this.parseNoticePhoto(selected.id, tempFilePath);
        }
      });
    },

    async parseNoticePhoto(schoolClassId: number, filePath: string) {
      this.setData({
        parsingPhoto: true,
        aiFallbackMessage: "",
        draftError: "",
        errorMessage: "",
        noticeMessage: ""
      });

      try {
        const result = await ApiClient.parseHomeworkNoticePhoto({
          school_class_id: schoolClassId,
          homework_date: this.data.homeworkDate,
          filePath
        });

        // Guard against stale async response if the tutor switched school classes mid-flight.
        if (this.data.selectedClass?.id !== schoolClassId) {
          return;
        }

        if (result.fallback_to_manual || result.ai_status === "ai_fallback") {
          this.setData({
            aiFallbackMessage: result.message || "AI 识图超时或失败，已无缝切换为手动快捷添加。",
            showManualForm: true,
            draftItems: [],
            draftSourceMediaAssetId: result.source_media_asset_id
          });
          return;
        }

        const drafts: HomeworkDraftItem[] = (result.draft_items || []).map((entry) => ({
          localId: nextDraftId(),
          subject: entry.subject,
          title: entry.title,
          estimated_minutes: entry.estimated_minutes || 20,
          source: "ai_ocr"
        }));

        this.setData({
          draftItems: drafts,
          draftSourceMediaAssetId: result.source_media_asset_id,
          draftError: "",
          noticeMessage: result.message || `已识别 ${drafts.length} 条作业草稿，请核对后确认保存。`
        });
      } catch (error) {
        if (this.data.selectedClass?.id !== schoolClassId) {
          return;
        }
        if (error instanceof ApiRequestError && error.code === "content_safety_rejected") {
          this.setData({ errorMessage: error.message });
        } else {
          this.setData({
            aiFallbackMessage:
              error instanceof ApiRequestError
                ? `${error.message}，已为您切换为手动快捷添加。`
                : "AI 识图连接异常，已为您切换为手动快捷添加。",
            showManualForm: true
          });
        }
      } finally {
        this.setData({ parsingPhoto: false });
      }
    },

    patchDraftItem(idx: number, patch: Partial<HomeworkDraftItem>) {
      const next = this.data.draftItems.slice();
      if (!next[idx]) {
        return;
      }
      next[idx] = { ...next[idx], ...patch };
      this.setData({ draftItems: next, draftError: "" });
    },

    onDraftSubjectSelect(event: WechatMiniprogram.BaseEvent) {
      const idx = Number(event.currentTarget.dataset.index);
      const subject = String(event.currentTarget.dataset.subject || "其他");
      this.patchDraftItem(idx, { subject });
    },

    onDraftTitleInput(event: WechatMiniprogram.CustomEvent<{ value: string }>) {
      const idx = Number(event.currentTarget.dataset.index);
      this.patchDraftItem(idx, { title: event.detail?.value || "" });
    },

    onDraftMinutesSelect(event: WechatMiniprogram.BaseEvent) {
      const idx = Number(event.currentTarget.dataset.index);
      const minutes = Number(event.currentTarget.dataset.minutes || 20);
      this.patchDraftItem(idx, { estimated_minutes: minutes });
    },

    onRemoveDraftItem(event: WechatMiniprogram.BaseEvent) {
      const idx = Number(event.currentTarget.dataset.index);
      const next = this.data.draftItems.filter((_, i) => i !== idx);
      this.setData({ draftItems: next, draftError: "" });
    },

    onAddEmptyDraftItem() {
      const next = this.data.draftItems.concat({
        localId: nextDraftId(),
        subject: "数学",
        title: "",
        estimated_minutes: 20,
        source: "manual"
      });
      this.setData({ draftItems: next, draftError: "" });
    },

    onDiscardDraft() {
      this.setData({
        draftItems: [],
        draftSourceMediaAssetId: null,
        draftError: "",
        noticeMessage: ""
      });
    },

    async onConfirmDraftSave() {
      const selected = this.data.selectedClass;
      if (!selected) {
        return;
      }

      const cleaned = this.data.draftItems
        .map((d) => ({
          subject: d.subject.trim() || "其他",
          title: d.title.trim(),
          estimated_minutes: d.estimated_minutes || 20,
          source: d.source
        }))
        .filter((d) => d.title.length > 0);

      if (cleaned.length === 0) {
        this.setData({ draftError: "请至少保留一条非空作业内容后再确认保存" });
        return;
      }

      this.setData({ submitting: true, draftError: "", errorMessage: "", noticeMessage: "" });
      try {
        // Always append confirmed AI draft items so concurrently added entries by other tutors are preserved.
        const payload = await ApiClient.saveSchoolHomeworkList({
          school_class_id: selected.id,
          homework_date: this.data.homeworkDate,
          source_media_asset_id: this.data.draftSourceMediaAssetId,
          mode: "append",
          items: cleaned
        });
        this.applyPayload(payload);
        this.setData({
          draftItems: [],
          draftSourceMediaAssetId: null,
          draftError: "",
          aiFallbackMessage: "",
          studentBoardSyncNonce: this.data.studentBoardSyncNonce + 1,
          noticeMessage: `已保存 ${cleaned.length} 条学校作业，同班 ${payload.synced_in_care_students_count} 位在托学员已自动同步。`
        });
      } catch (error) {
        this.setData({
          draftError: error instanceof ApiRequestError ? error.message : "保存作业草稿失败，请重试"
        });
      } finally {
        this.setData({ submitting: false });
      }
    },

    onDeleteItem(event: WechatMiniprogram.BaseEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const title = String(event.currentTarget.dataset.title || "");
      if (!id) {
        return;
      }

      wx.showModal({
        title: "确认移除该条作业？",
        content: `移除“${title}”后，同日校班级所有在托学员的今日清单将同步移除该条。`,
        confirmText: "确认移除",
        confirmColor: "#C83E37",
        success: async (res) => {
          if (!res.confirm) {
            return;
          }
          try {
            const payload = await ApiClient.deleteSchoolHomeworkItem(id);
            this.applyPayload(payload);
            this.setData({
              studentBoardSyncNonce: this.data.studentBoardSyncNonce + 1,
              noticeMessage: "已从当日学校作业清单移除该条目。"
            });
          } catch (error) {
            this.setData({
              errorMessage: error instanceof ApiRequestError ? error.message : "移除失败，请重试"
            });
          }
        }
      });
    }
  }
});
