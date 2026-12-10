import { MistakeStatus, MistakeSubject } from "../types/mistake";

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

export function previewSinglePhoto(url: string): void {
  if (!url) {
    return;
  }
  wx.previewImage({ current: url, urls: [url] });
}
