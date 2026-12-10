import {
  GrowthReportPeriodType,
  ParentGrowthReportsPayload,
  StaffGrowthReportDetailPayload,
  StaffGrowthReportsPayload
} from "../../types/growth-report";
import { requestJson } from "../http";

export const growthReportsApi = {
  fetchStaffGrowthReports(studentId: number): Promise<StaffGrowthReportsPayload> {
    return requestJson<StaffGrowthReportsPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/growth_reports`
    });
  },

  fetchStaffGrowthReport(
    studentId: number,
    reportId: number
  ): Promise<StaffGrowthReportDetailPayload> {
    return requestJson<StaffGrowthReportDetailPayload>({
      method: "GET",
      path: `/staff/students/${studentId}/growth_reports/${reportId}`
    });
  },

  createStaffGrowthReport(
    studentId: number,
    payload: { period_type: GrowthReportPeriodType; reference_date?: string }
  ): Promise<StaffGrowthReportDetailPayload> {
    return requestJson<StaffGrowthReportDetailPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/growth_reports`,
      data: payload as Record<string, unknown>
    });
  },

  updateStaffGrowthReport(
    studentId: number,
    reportId: number,
    payload: {
      ai_summary?: string;
      ai_advice?: string;
      early_handwriting_photo_id?: number | null;
      latest_handwriting_photo_id?: number | null;
    }
  ): Promise<StaffGrowthReportDetailPayload> {
    return requestJson<StaffGrowthReportDetailPayload>({
      method: "POST",
      overrideMethod: "PATCH",
      path: `/staff/students/${studentId}/growth_reports/${reportId}`,
      data: payload as Record<string, unknown>
    });
  },

  retryStaffGrowthReport(
    studentId: number,
    reportId: number
  ): Promise<StaffGrowthReportDetailPayload> {
    return requestJson<StaffGrowthReportDetailPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/growth_reports/${reportId}/retry`
    });
  },

  applyStaffGrowthReportTemplate(
    studentId: number,
    reportId: number
  ): Promise<StaffGrowthReportDetailPayload> {
    return requestJson<StaffGrowthReportDetailPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/growth_reports/${reportId}/apply_template`
    });
  },

  confirmSendStaffGrowthReport(
    studentId: number,
    reportId: number,
    payload: { ai_summary?: string; ai_advice?: string }
  ): Promise<StaffGrowthReportDetailPayload> {
    return requestJson<StaffGrowthReportDetailPayload>({
      method: "POST",
      path: `/staff/students/${studentId}/growth_reports/${reportId}/confirm_send`,
      data: payload as Record<string, unknown>
    });
  },

  fetchParentGrowthReports(studentId: number): Promise<ParentGrowthReportsPayload> {
    return requestJson<ParentGrowthReportsPayload>({
      method: "GET",
      path: `/parent/students/${studentId}/growth_reports`
    });
  }
};
