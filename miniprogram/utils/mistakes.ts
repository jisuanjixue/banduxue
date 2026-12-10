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

export function previewSinglePhoto(url: string): void {
  if (!url) {
    return;
  }
  wx.previewImage({ current: url, urls: [url] });
}
