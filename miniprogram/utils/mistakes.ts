import {
  MistakeGuideCardItem,
  MistakeRecordItem,
  MistakeReviewSettlementSummary,
  MistakeStatus,
  MistakeSubject
} from "../types/mistake";

export const MISTAKE_SUBJECT_FILTER_OPTIONS = [
  { key: "", label: "全部" },
  { key: "数学", label: "数学" },
  { key: "语文", label: "语文" },
  { key: "英语", label: "英语" }
];

export const MISTAKE_SUBJECT_EDIT_OPTIONS: MistakeSubject[] = ["数学", "语文", "英语"];

export const MISTAKE_STATUS_FILTER_OPTIONS = [
  { key: "", label: "全部状态" },
  { key: "pending_correction", label: "待订正" },
  { key: "corrected_on_site", label: "当场已订正" },
  { key: "mastered", label: "巩固已通关" }
];

export const MISTAKE_STATUS_EDIT_OPTIONS: Array<{ key: MistakeStatus; label: string }> = [
  { key: "pending_correction", label: "待订正" },
  { key: "corrected_on_site", label: "当场已订正" },
  { key: "mastered", label: "巩固已通关" }
];

export function parseKnowledgeTags(rawText: string): string[] {
  return String(rawText || "")
    .split(/[,，、;\n]+/)
    .map((tag) => tag.trim())
    .filter((tag) => tag.length > 0);
}

export interface MistakeFormValidationResult {
  valid: boolean;
  summary: string;
  cause: string;
  tags: string[];
  summaryError: string;
  tagsError: string;
  causeError: string;
}

export function validateMistakeForm(input: {
  summary: string;
  tagsText: string;
  cause: string;
}): MistakeFormValidationResult {
  const summary = String(input.summary || "").trim();
  const cause = String(input.cause || "").trim();
  const tags = parseKnowledgeTags(input.tagsText);

  const summaryError = summary ? "" : "请填写错题题干摘要";
  const tagsError = tags.length > 0 ? "" : "请至少填写 1 个小学知识点标签（多个标签用逗号分隔）";
  const causeError = cause ? "" : "请填写错因诊断说明";

  return {
    valid: !summaryError && !tagsError && !causeError,
    summary,
    cause,
    tags,
    summaryError,
    tagsError,
    causeError
  };
}

export const MAX_PRACTICE_SHEET_MISTAKES = 10;

// Orders selected mistake IDs so due/overdue review mistakes appear first in server priority order,
// deduplicating and capping cleanly at PracticeSheet::MAX_MISTAKES (10).
export function prioritizePracticeMistakeIds(
  selectedIds: number[],
  duePreselectedIds: number[],
  maxCount = MAX_PRACTICE_SHEET_MISTAKES
): number[] {
  const cleanSelected = Array.from(
    new Set((selectedIds || []).map((id) => Number(id)).filter((id) => id > 0))
  );
  const cleanDue = Array.from(
    new Set((duePreselectedIds || []).map((id) => Number(id)).filter((id) => id > 0))
  );

  if (cleanSelected.length === 0) {
    return cleanDue.slice(0, maxCount);
  }

  const selectedSet = new Set(cleanSelected);
  const dueFirst = cleanDue.filter((id) => selectedSet.has(id));
  const dueSet = new Set(dueFirst);
  const remaining = cleanSelected.filter((id) => !dueSet.has(id));
  return [...dueFirst, ...remaining].slice(0, maxCount);
}

export function generateReviewIdempotencyKey(sheetId: number): string {
  const randomSuffix = Math.random().toString(36).slice(2, 10);
  return `ps_${sheetId}_${Date.now()}_${randomSuffix}`;
}

export function formatReviewSettlementNotice(
  summary: MistakeReviewSettlementSummary,
  idempotentReplay = false
): string {
  const parts: string[] = [];
  if (summary.advanced_to_day_3_count && summary.advanced_to_day_3_count > 0) {
    parts.push(`${summary.advanced_to_day_3_count} 题推进至待 3 天复测`);
  }
  if (summary.advanced_to_day_7_count > 0) {
    parts.push(`${summary.advanced_to_day_7_count} 题推进至待 7 天复测`);
  }
  if (summary.advanced_to_day_21_count > 0) {
    parts.push(`${summary.advanced_to_day_21_count} 题推进至待 21 天复测`);
  }
  if (summary.mastered_count > 0) {
    parts.push(`${summary.mastered_count} 题晋级巩固已通关`);
  }
  if (summary.failed_count > 0) {
    parts.push(`${summary.failed_count} 题回流待订正`);
  }
  const detail = parts.length > 0 ? parts.join("，") : `共结算 ${summary.total_count} 题`;
  return idempotentReplay ? `已同步原复测结算结果：${detail}。` : `已完成本卷复测结算：${detail}。`;
}

export function previewSinglePhoto(url: string): void {
  if (!url) {
    return;
  }
  wx.previewImage({ current: url, urls: [url] });
}

// Builds a minimal MistakeRecordItem envelope for opening the shared <tutor-guide-card-modal>
// from bundled DailyReport or PracticeSheet preview rows without duplicating object literals.
export function buildGuideCardModalMistake(params: {
  id: number;
  studentId: number;
  campusId: number;
  recordedDate: string;
  grade: number;
  subject: MistakeSubject;
  questionSummary: string;
  knowledgeTags: string[];
  status?: MistakeStatus;
  statusLabel?: string;
  nextStatus?: MistakeStatus;
  nextStatusLabel?: string;
  sourceLabel?: string;
  guideCard?: MistakeGuideCardItem | null;
}): MistakeRecordItem {
  const status = params.status || "pending_correction";
  return {
    id: params.id,
    student_id: params.studentId,
    campus_id: params.campusId,
    daily_report_id: null,
    daily_report_photo_id: null,
    mistake_extraction_id: null,
    recorded_date: params.recordedDate,
    grade: params.grade,
    subject: params.subject,
    question_summary: params.questionSummary,
    knowledge_tags: params.knowledgeTags,
    cause_diagnosis: "",
    status,
    status_label: params.statusLabel || "待订正",
    next_status: params.nextStatus || "corrected_on_site",
    next_status_label: params.nextStatusLabel || "推进为：当场已订正",
    status_updated_at: null,
    status_updated_time_label: null,
    status_updated_by_name: null,
    updated_by_name: null,
    source: "manual",
    source_label: params.sourceLabel || "错题记录",
    source_media_asset_id: null,
    source_photo: null,
    created_at: null,
    updated_at: null,
    guide_card: params.guideCard || null
  };
}
