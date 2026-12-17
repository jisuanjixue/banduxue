import {
  DailyReportRecord,
  ParentDailyOverviewPayload,
  ParentDailyReportsPayload,
  PinnedNextDayNote,
  StaffDailyReportGuideCardEditInput,
  StaffDailyReportPayload
} from "../../types/daily-report";
import { ManagerSupervisionDashboardPayload } from "../../types/supervision";
import { buildQueryString, requestJson, uploadFileJson } from "../http";

export const dailyReportsSupervisionApi = {
  fetchStaffDailyReport(studentId: number, date?: string): Promise<StaffDailyReportPayload> {
    const query = buildQueryString({ date });
    return requestJson<StaffDailyReportPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/daily_report${query}`
    });
  },

  uploadDailyReportPhoto(
    studentId: number,
    params: {
      report_date: string;
      filePath: string;
      is_handwriting_sample?: boolean;
      contains_mistake?: boolean;
    }
  ): Promise<StaffDailyReportPayload> {
    return uploadFileJson<StaffDailyReportPayload>({
      path: `/staff/students/${studentId}/daily_report/photos`,
      filePath: params.filePath,
      name: "file",
      formData: {
        report_date: params.report_date,
        is_handwriting_sample: String(Boolean(params.is_handwriting_sample)),
        contains_mistake: String(Boolean(params.contains_mistake))
      }
    });
  },

  updateDailyReportPhoto(
    studentId: number,
    photoId: number,
    payload: { is_handwriting_sample?: boolean; contains_mistake?: boolean }
  ): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/staff/students/${studentId}/daily_report/photos/${photoId}`,
      data: payload as Record<string, unknown>
    });
  },

  deleteDailyReportPhoto(studentId: number, photoId: number): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "DELETE",
      path: `/staff/students/${studentId}/daily_report/photos/${photoId}`
    });
  },

  uploadDailyReportVoice(
    studentId: number,
    params: { report_date: string; filePath: string }
  ): Promise<StaffDailyReportPayload> {
    return uploadFileJson<StaffDailyReportPayload>({
      path: `/staff/students/${studentId}/daily_report/voice`,
      filePath: params.filePath,
      name: "file",
      formData: { report_date: params.report_date }
    });
  },

  generateDailyReportDraft(
    studentId: number,
    payload: { report_date?: string; tutor_notes?: string }
  ): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/daily_report/generate`,
      data: payload as Record<string, unknown>
    });
  },

  applyDailyReportTemplate(
    studentId: number,
    reportDate?: string
  ): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/daily_report/apply_template`,
      data: { report_date: reportDate }
    });
  },

  confirmSendDailyReport(
    studentId: number,
    payload: {
      report_date?: string;
      ai_highlight?: string;
      ai_detail?: string;
      ai_advice?: string;
      habit_rule_ids?: number[];
      guide_card_mistake_ids?: number[];
      guide_card_edits?: StaffDailyReportGuideCardEditInput[];
    }
  ): Promise<StaffDailyReportPayload> {
    return requestJson<StaffDailyReportPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/daily_report/confirm_send`,
      data: payload as Record<string, unknown>
    });
  },

  fetchParentDailyOverview(studentId: number, date?: string): Promise<ParentDailyOverviewPayload> {
    const query = buildQueryString({ date });
    return requestJson<ParentDailyOverviewPayload>({
      method: "GET",
      path: `/parent/students/${studentId}/daily_overview${query}`
    });
  },

  fetchParentDailyReports(studentId: number, date?: string): Promise<ParentDailyReportsPayload> {
    const query = buildQueryString({ date });
    return requestJson<ParentDailyReportsPayload>({
      method: "GET",
      path: `/parent/students/${studentId}/daily_reports${query}`
    });
  },

  reactToDailyReport(
    studentId: number,
    reportId: number,
    reaction: string
  ): Promise<{ report: DailyReportRecord }> {
    return requestJson<{ report: DailyReportRecord }>({
      method: "POST",
      path: `/parent/students/${studentId}/daily_reports/${reportId}/reaction`,
      data: { reaction }
    });
  },

  saveDailyReportNextDayNote(
    studentId: number,
    reportId: number,
    nextDayNote: string
  ): Promise<{ report: DailyReportRecord }> {
    return requestJson<{ report: DailyReportRecord }>({
      method: "PUT",
      path: `/parent/students/${studentId}/daily_reports/${reportId}/next_day_note`,
      data: { next_day_note: nextDayNote }
    });
  },

  acknowledgeNextDayNote(reportId: number): Promise<{ pinned_next_day_note: PinnedNextDayNote }> {
    return requestJson<{ pinned_next_day_note: PinnedNextDayNote }>({
      method: "POST",
      path: `/staff/daily_reports/${reportId}/acknowledge_next_day_note`
    });
  },

  fetchManagerSupervisionDashboard(params: {
    campus_id?: number | null;
    care_group_id?: number | null;
    date?: string;
    period_days?: number;
  } = {}): Promise<ManagerSupervisionDashboardPayload> {
    const query = buildQueryString(params as Record<string, unknown>);
    return requestJson<ManagerSupervisionDashboardPayload>({
      method: "GET",
      path: `/manager/supervision_dashboard${query}`
    });
  }
};
