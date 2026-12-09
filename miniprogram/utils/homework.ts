export const DEFAULT_SUBJECT_PRESETS = ["语文", "数学", "英语", "科学", "习惯与阅读", "其他"];
export const CUSTOM_ESTIMATE_PRESETS = [10, 15, 20, 30, 45];

export function subjectBadgeClass(subject: string): string {
  if (subject === "数学") {
    return "tag-green";
  }
  if (subject === "语文" || subject === "英语") {
    return "tag-amber";
  }
  return "tag-gray";
}
