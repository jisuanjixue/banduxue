import {
  HabitPointRuleItem,
  HonorBadgeItem,
  StudentHabitPointsPayload
} from "../../types/incentive";
import { requestJson } from "../http";

export const incentivesApi = {
  fetchCampusHabitRules(
    campusId: number
  ): Promise<{ campus_id: number; habit_point_rules: HabitPointRuleItem[] }> {
    return requestJson({
      method: "GET",
      path: `/manager/campuses/${campusId}/habit_point_rules`
    });
  },

  createCampusHabitRule(
    campusId: number,
    payload: { label: string; points: number; active?: boolean }
  ): Promise<{ habit_point_rule: HabitPointRuleItem }> {
    return requestJson({
      method: "POST",
      path: `/manager/campuses/${campusId}/habit_point_rules`,
      data: payload as Record<string, unknown>
    });
  },

  updateCampusHabitRule(
    campusId: number,
    ruleId: number,
    payload: { label?: string; points?: number; active?: boolean }
  ): Promise<{ habit_point_rule: HabitPointRuleItem }> {
    return requestJson({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/manager/campuses/${campusId}/habit_point_rules/${ruleId}`,
      data: payload as Record<string, unknown>
    });
  },

  deleteCampusHabitRule(campusId: number, ruleId: number): Promise<{ deleted_id: number }> {
    return requestJson({
      method: "DELETE",
      path: `/manager/campuses/${campusId}/habit_point_rules/${ruleId}`
    });
  },

  fetchCampusHonorBadges(
    campusId: number
  ): Promise<{ campus_id: number; available_icon_keys: string[]; honor_badges: HonorBadgeItem[] }> {
    return requestJson({
      method: "GET",
      path: `/manager/campuses/${campusId}/honor_badges`
    });
  },

  createCampusHonorBadge(
    campusId: number,
    payload: {
      name: string;
      icon_key: string;
      required_total_points: number;
      description?: string;
      active?: boolean;
    }
  ): Promise<{ honor_badge: HonorBadgeItem }> {
    return requestJson({
      method: "POST",
      path: `/manager/campuses/${campusId}/honor_badges`,
      data: payload as Record<string, unknown>
    });
  },

  updateCampusHonorBadge(
    campusId: number,
    badgeId: number,
    payload: {
      name?: string;
      icon_key?: string;
      required_total_points?: number;
      description?: string;
      active?: boolean;
    }
  ): Promise<{ honor_badge: HonorBadgeItem }> {
    return requestJson({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/manager/campuses/${campusId}/honor_badges/${badgeId}`,
      data: payload as Record<string, unknown>
    });
  },

  deleteCampusHonorBadge(campusId: number, badgeId: number): Promise<{ deleted_id: number }> {
    return requestJson({
      method: "DELETE",
      path: `/manager/campuses/${campusId}/honor_badges/${badgeId}`
    });
  },

  fetchStaffStudentHabitPoints(studentId: number): Promise<StudentHabitPointsPayload> {
    return requestJson<StudentHabitPointsPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/habit_points`
    });
  },

  redeemStaffStudentHabitPoints(
    studentId: number,
    payload: { points: number; reward_name: string }
  ): Promise<StudentHabitPointsPayload> {
    return requestJson<StudentHabitPointsPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/habit_points/redeem`,
      data: payload as Record<string, unknown>
    });
  },

  fetchParentStudentHabitPoints(studentId: number): Promise<StudentHabitPointsPayload> {
    return requestJson<StudentHabitPointsPayload>({
      method: "GET",
      path: `/parent/students/${studentId}/habit_points`
    });
  }
};
