import { acquisitionApi } from "./api/acquisition";
import { attendanceHomeworkApi } from "./api/attendance-homework";
import { authOrgApi } from "./api/auth-org";
import { dailyReportsSupervisionApi } from "./api/daily-reports-supervision";
import { growthReportsApi } from "./api/growth-reports";
import { incentivesApi } from "./api/incentives";
import { mistakesApi } from "./api/mistakes";
import { practiceSheetsApi } from "./api/practice-sheets";
import { studentsFamilyApi } from "./api/students-family";
import { tutoringProfileApi } from "./api/tutoring-profile";

export { ApiRequestError, bindApiAuthHandlers } from "./http";

// Composed domain API client preserving full backwards compatibility across all pages and components.
export const ApiClient = {
  ...authOrgApi,
  ...studentsFamilyApi,
  ...attendanceHomeworkApi,
  ...dailyReportsSupervisionApi,
  ...mistakesApi,
  ...practiceSheetsApi,
  ...incentivesApi,
  ...growthReportsApi,
  ...acquisitionApi,
  ...tutoringProfileApi
};
