import { DailyReportStudentBrief, ReadonlyExpiredNotice } from "./daily-report";
import { IconName } from "./session";

export interface HabitPointRuleItem {
  id: number;
  campus_id: number;
  label: string;
  points: number;
  active: boolean;
  position: number;
}

export interface HonorBadgeItem {
  id: number;
  campus_id: number;
  name: string;
  icon_key: IconName;
  required_total_points: number;
  description: string;
  active: boolean;
  position: number;
}

export interface AwardedHabitRuleSnapshot {
  rule_id: number;
  label: string;
  points: number;
}

export interface NewlyUnlockedBadgeItem {
  student_badge_id: number;
  honor_badge_id: number | null;
  name: string;
  icon_key: IconName;
  required_total_points: number;
  unlocked_on: string;
}

export interface HabitAwardResult {
  awarded_points: number;
  balance_after: number;
  total_earned_after: number;
  newly_unlocked_badges: NewlyUnlockedBadgeItem[];
}

export interface BadgeWallItem {
  key: string;
  honor_badge_id: number | null;
  student_badge_id: number | null;
  name: string;
  icon_key: IconName;
  description: string;
  required_total_points: number;
  unlocked: boolean;
  unlocked_on: string | null;
  remaining_points: number;
}

export interface HabitPointLedgerItem {
  id: number;
  student_id: number;
  daily_report_id: number | null;
  entry_type: "daily_report_award" | "referral_reward" | "offline_redemption";
  points_delta: number;
  balance_after: number;
  title: string;
  reward_name: string | null;
  awarded_rules: AwardedHabitRuleSnapshot[];
  operator_name: string;
  created_at: string | null;
  time_label: string;
}

export interface StudentHabitPointsPayload {
  student: DailyReportStudentBrief;
  balance: number;
  total_earned: number;
  badges: BadgeWallItem[];
  ledgers: HabitPointLedgerItem[];
  readonly_expired_notice?: ReadonlyExpiredNotice | null;
  ledger?: HabitPointLedgerItem;
}
