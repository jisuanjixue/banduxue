import { ParentReferralShareCard } from "./acquisition";
import { AttendanceShareCard } from "./attendance";
import { DailyReportShareCard } from "./daily-report";
import { ParentInvitationIssued } from "./family";

// Single canonical share-sheet payload shared across all roles and tabs
// (parent invitations, attendance notices, future daily reports, posters, and trial passes).
export interface ShareSheetPayload {
  sheetTitle: string;
  cardTitle: string;
  cardSubtitle: string;
  sharePath: string;
  buttonText: string;
  imageUrl?: string;
  devPreviewPath?: string;
}

export function buildInvitationSharePayload(invitation: ParentInvitationIssued): ShareSheetPayload {
  const isPrimary = invitation.invitation_type === "primary_parent";
  return {
    sheetTitle: isPrimary ? "转发首位家长绑定卡片" : "转发家庭共享邀请卡片",
    cardTitle: invitation.share_title,
    cardSubtitle: `学员：${invitation.student_nickname}（${invitation.student_grade}年级）· 剩余可绑名额 ${invitation.remaining_quota} 位`,
    sharePath: invitation.share_path,
    buttonText: "立即转发微信邀请卡片",
    devPreviewPath: invitation.share_path
  };
}

export function buildAttendanceSharePayload(card: AttendanceShareCard): ShareSheetPayload {
  return {
    sheetTitle: "转发今日安全到离校卡片",
    cardTitle: card.title,
    cardSubtitle: card.summary,
    sharePath: card.path,
    buttonText: "一键转发微信到离校卡片"
  };
}

export function buildDailyReportSharePayload(card: DailyReportShareCard): ShareSheetPayload {
  return {
    sheetTitle: "转发每日学情日报微信卡片",
    cardTitle: card.title,
    cardSubtitle: card.summary,
    sharePath: card.path,
    buttonText: "一键转发给家长微信"
  };
}

export function buildTrialPassReferralSharePayload(
  card: ParentReferralShareCard,
  imageUrl?: string
): ShareSheetPayload {
  return {
    sheetTitle: "邀请同班好朋友免费试托",
    cardTitle: card.share_title,
    cardSubtitle: card.share_subtitle,
    sharePath: card.share_path,
    buttonText: card.button_text,
    imageUrl,
    devPreviewPath: card.dev_preview_path
  };
}
