// Deep headless module for the Manager Student Lifecycle & Renewal panel (管理员学员续期).
// Eliminates cross-campus form option races, guards quick-renew / archive / invite / save
// behind a single-flight ActivityPhase lock, preserves active filters across refreshNonce
// reloads, and cleanly disposes all in-flight guards on component unmount.

import { ParentInvitationIssued } from "../types/family";
import { CampusItem, CareGroupItem, SchoolClassItem } from "../types/organization";
import { buildInvitationSharePayload, ShareSheetPayload } from "../types/share";
import {
  ManagerStudentsPayload,
  ManagerStudentsSummary,
  StudentFilterParams,
  StudentItem,
  StudentLifecycleStatus,
  StudentUpsertPayload
} from "../types/student";
import { addDaysIsoDate } from "../utils/date";
import { FeedbackGateway } from "../utils/feedback";
import { formatApiError, RequestGuard, ScopedAsyncController } from "../utils/request-guard";

export type ManagerStudentStatusFilterKey =
  | "all"
  | "in_care"
  | "expiring_soon"
  | "expired"
  | "archived";

export type ManagerStudentMoreAction =
  | "invite"
  | "redeem"
  | "growth"
  | "profile"
  | "edit"
  | "archive";

export interface DecoratedManagerStudentItem extends StudentItem {
  avatar_char: string;
}

export interface ManagerStudentFormState {
  full_name: string;
  nickname: string;
  campusIndex: number;
  gradeIndex: number;
  classIndex: number;
  groupIndex: number;
  care_expires_on: string;
}

export const MANAGER_STUDENT_GRADE_VALUES = [1, 2, 3, 4, 5, 6];
export const MANAGER_STUDENT_GRADE_LABELS = [
  "1 年级",
  "2 年级",
  "3 年级",
  "4 年级",
  "5 年级",
  "6 年级"
];
export const MANAGER_STUDENT_STATUS_TABS: Array<{
  key: ManagerStudentStatusFilterKey;
  label: string;
}> = [
  { key: "all", label: "全部" },
  { key: "in_care", label: "在托" },
  { key: "expiring_soon", label: "即将到期" },
  { key: "expired", label: "已到期" },
  { key: "archived", label: "已归档" }
];

export const EMPTY_MANAGER_STUDENTS_SUMMARY: ManagerStudentsSummary = {
  total_count: 0,
  in_care_count: 0,
  expired_count: 0,
  archived_count: 0,
  expiring_soon_count: 0
};

// 1:1 view projection for components/manager-students-panel/index.wxml bindings.
export interface ManagerStudentsViewState {
  loading: boolean;
  submitting: boolean;
  panelError: string;

  campuses: CampusItem[];
  filterGroups: CareGroupItem[];
  filterClasses: SchoolClassItem[];
  campusFilterLabels: string[];
  groupFilterLabels: string[];
  classFilterLabels: string[];
  filterCampusIndex: number;
  filterGroupIndex: number;
  filterClassIndex: number;

  statusTabs: typeof MANAGER_STUDENT_STATUS_TABS;
  statusFilter: ManagerStudentStatusFilterKey;

  students: DecoratedManagerStudentItem[];
  expiringSoonStudents: StudentItem[];
  moreSheetVisible: boolean;
  activeMoreStudent: DecoratedManagerStudentItem | null;
  redeemModalVisible: boolean;
  redeemStudentId: number;
  redeemStudentName: string;
  growthDrawerVisible: boolean;
  growthStudentId: number;
  growthStudentName: string;
  profileDrawerVisible: boolean;
  profileStudentId: number;
  profileStudentName: string;
  summary: ManagerStudentsSummary;

  drawerOpen: boolean;
  editingId: number;
  editingLifecycleStatus: StudentLifecycleStatus;
  drawerError: string;
  fieldErrors: Record<string, string>;
  gradeLabels: string[];
  formCampusLabels: string[];
  formClasses: SchoolClassItem[];
  formClassLabels: string[];
  formGroups: CareGroupItem[];
  formGroupLabels: string[];
  studentForm: ManagerStudentFormState;
}

// Remote-but-owned Seam: 9 Rails 8 Organization, Student, and Parent Invitation endpoints.
export interface ManagerStudentsBackendPort {
  fetchCampuses(): Promise<{ campuses: CampusItem[] }>;
  fetchCareGroups(campusId: number): Promise<{ care_groups: CareGroupItem[] }>;
  fetchSchoolClasses(campusId: number): Promise<{ school_classes: SchoolClassItem[] }>;
  fetchManagerStudents(filters: StudentFilterParams): Promise<ManagerStudentsPayload>;
  createStudent(payload: StudentUpsertPayload): Promise<{ student: StudentItem }>;
  updateStudent(
    id: number,
    payload: Partial<StudentUpsertPayload>
  ): Promise<{ student: StudentItem }>;
  renewStudent(
    id: number,
    payload: { extend_days: number }
  ): Promise<{ student: StudentItem }>;
  archiveStudent(id: number): Promise<{ student: StudentItem }>;
  issuePrimaryParentInvitation(studentId: number): Promise<{ invitation: ParentInvitationIssued }>;
}

// Narrow Feedback & Host seams.
export type ManagerStudentsFeedbackPort = Pick<FeedbackGateway, "showConfirm" | "showToast">;

export interface ManagerStudentsHost {
  render(patch: Partial<ManagerStudentsViewState>): void;
  openShare(payload: ShareSheetPayload): void;
}

export interface ManagerStudentsFlowOptions {
  defaultExpiryDate?: () => string;
}

export interface ManagerStudentsFlow {
  getState(): Readonly<ManagerStudentsViewState>;
  bootstrap(): Promise<void>;
  handleRefreshNonce(refreshNonce: number): Promise<void>;
  selectFilterCampus(index: number): Promise<void>;
  selectFilterGroup(index: number): Promise<void>;
  selectFilterClass(index: number): Promise<void>;
  selectStatusFilter(key: ManagerStudentStatusFilterKey): Promise<void>;
  openCreateStudent(): Promise<void>;
  openEditStudent(studentId: number): Promise<void>;
  closeDrawer(): void;
  setFormTextField(field: "full_name" | "nickname", value: string): void;
  selectFormCampus(index: number): Promise<void>;
  selectFormGrade(index: number): void;
  selectFormClass(index: number): void;
  selectFormGroup(index: number): void;
  setFormExpiresOn(dateStr: string): void;
  submitStudent(): Promise<void>;
  quickRenew(studentId: number): Promise<void>;
  invitePrimaryParent(studentId: number): Promise<void>;
  archiveStudent(studentId: number): Promise<void>;
  openMoreSheet(studentId: number): void;
  closeMoreSheet(): void;
  handleMoreAction(action: ManagerStudentMoreAction): Promise<void>;
  openRedeemModal(studentId: number, studentName: string): void;
  closeRedeemModal(): void;
  openGrowthDrawer(studentId: number, studentName: string): void;
  closeGrowthDrawer(): void;
  openProfileDrawer(studentId: number, studentName: string): void;
  closeProfileDrawer(): void;
  reloadStudents(): Promise<void>;
  dispose(): void;
}

// --- Private Functional Core ---

// Mutually exclusive activity phase prevents duplicate +30d renewals, archive prompts,
// and concurrent primary-parent invitation calls.
type ActivityPhase = "idle" | "prompting" | "mutating" | "submitting";

interface ManagerStudentsCoreState {
  loading: boolean;
  phase: ActivityPhase;
  loadingFormOptions: boolean;
  formCampusId: number;
  panelError: string;

  campuses: CampusItem[];
  filterGroups: CareGroupItem[];
  filterClasses: SchoolClassItem[];
  campusFilterLabels: string[];
  groupFilterLabels: string[];
  classFilterLabels: string[];
  filterCampusIndex: number;
  filterGroupIndex: number;
  filterClassIndex: number;

  statusFilter: ManagerStudentStatusFilterKey;

  students: DecoratedManagerStudentItem[];
  expiringSoonStudents: StudentItem[];
  moreSheetVisible: boolean;
  activeMoreStudent: DecoratedManagerStudentItem | null;
  redeemModalVisible: boolean;
  redeemStudentId: number;
  redeemStudentName: string;
  growthDrawerVisible: boolean;
  growthStudentId: number;
  growthStudentName: string;
  profileDrawerVisible: boolean;
  profileStudentId: number;
  profileStudentName: string;
  summary: ManagerStudentsSummary;

  drawerOpen: boolean;
  editingId: number;
  editingLifecycleStatus: StudentLifecycleStatus;
  drawerError: string;
  fieldErrors: Record<string, string>;
  formCampusLabels: string[];
  formClasses: SchoolClassItem[];
  formClassLabels: string[];
  formGroups: CareGroupItem[];
  formGroupLabels: string[];
  studentForm: ManagerStudentFormState;
}

const VIEW_STATE_KEYS: ReadonlyArray<keyof ManagerStudentsViewState> = [
  "loading",
  "submitting",
  "panelError",
  "campuses",
  "filterGroups",
  "filterClasses",
  "campusFilterLabels",
  "groupFilterLabels",
  "classFilterLabels",
  "filterCampusIndex",
  "filterGroupIndex",
  "filterClassIndex",
  "statusTabs",
  "statusFilter",
  "students",
  "expiringSoonStudents",
  "moreSheetVisible",
  "activeMoreStudent",
  "redeemModalVisible",
  "redeemStudentId",
  "redeemStudentName",
  "growthDrawerVisible",
  "growthStudentId",
  "growthStudentName",
  "profileDrawerVisible",
  "profileStudentId",
  "profileStudentName",
  "summary",
  "drawerOpen",
  "editingId",
  "editingLifecycleStatus",
  "drawerError",
  "fieldErrors",
  "gradeLabels",
  "formCampusLabels",
  "formClasses",
  "formClassLabels",
  "formGroups",
  "formGroupLabels",
  "studentForm"
];

function createInitialCoreState(defaultExpiry: string): ManagerStudentsCoreState {
  return {
    loading: false,
    phase: "idle",
    loadingFormOptions: false,
    formCampusId: 0,
    panelError: "",
    campuses: [],
    filterGroups: [],
    filterClasses: [],
    campusFilterLabels: ["全部校区"],
    groupFilterLabels: ["全部晚托组"],
    classFilterLabels: ["全部日校班级"],
    filterCampusIndex: 0,
    filterGroupIndex: 0,
    filterClassIndex: 0,
    statusFilter: "all",
    students: [],
    expiringSoonStudents: [],
    moreSheetVisible: false,
    activeMoreStudent: null,
    redeemModalVisible: false,
    redeemStudentId: 0,
    redeemStudentName: "",
    growthDrawerVisible: false,
    growthStudentId: 0,
    growthStudentName: "",
    profileDrawerVisible: false,
    profileStudentId: 0,
    profileStudentName: "",
    summary: { ...EMPTY_MANAGER_STUDENTS_SUMMARY },
    drawerOpen: false,
    editingId: 0,
    editingLifecycleStatus: "in_care",
    drawerError: "",
    fieldErrors: {},
    formCampusLabels: [],
    formClasses: [],
    formClassLabels: [],
    formGroups: [],
    formGroupLabels: [],
    studentForm: {
      full_name: "",
      nickname: "",
      campusIndex: 0,
      gradeIndex: 0,
      classIndex: 0,
      groupIndex: 0,
      care_expires_on: defaultExpiry
    }
  };
}

function projectView(core: ManagerStudentsCoreState): ManagerStudentsViewState {
  return {
    loading: core.loading,
    submitting: core.phase === "submitting",
    panelError: core.panelError,
    campuses: core.campuses,
    filterGroups: core.filterGroups,
    filterClasses: core.filterClasses,
    campusFilterLabels: core.campusFilterLabels,
    groupFilterLabels: core.groupFilterLabels,
    classFilterLabels: core.classFilterLabels,
    filterCampusIndex: core.filterCampusIndex,
    filterGroupIndex: core.filterGroupIndex,
    filterClassIndex: core.filterClassIndex,
    statusTabs: MANAGER_STUDENT_STATUS_TABS,
    statusFilter: core.statusFilter,
    students: core.students,
    expiringSoonStudents: core.expiringSoonStudents,
    moreSheetVisible: core.moreSheetVisible,
    activeMoreStudent: core.activeMoreStudent,
    redeemModalVisible: core.redeemModalVisible,
    redeemStudentId: core.redeemStudentId,
    redeemStudentName: core.redeemStudentName,
    growthDrawerVisible: core.growthDrawerVisible,
    growthStudentId: core.growthStudentId,
    growthStudentName: core.growthStudentName,
    profileDrawerVisible: core.profileDrawerVisible,
    profileStudentId: core.profileStudentId,
    profileStudentName: core.profileStudentName,
    summary: core.summary,
    drawerOpen: core.drawerOpen,
    editingId: core.editingId,
    editingLifecycleStatus: core.editingLifecycleStatus,
    drawerError: core.drawerError,
    fieldErrors: core.fieldErrors,
    gradeLabels: MANAGER_STUDENT_GRADE_LABELS,
    formCampusLabels: core.formCampusLabels,
    formClasses: core.formClasses,
    formClassLabels: core.formClassLabels,
    formGroups: core.formGroups,
    formGroupLabels: core.formGroupLabels,
    studentForm: core.studentForm
  };
}

function diffView(
  prev: ManagerStudentsViewState,
  next: ManagerStudentsViewState
): Partial<ManagerStudentsViewState> {
  const patch: Partial<ManagerStudentsViewState> = {};
  for (const key of VIEW_STATE_KEYS) {
    if (!Object.is(prev[key], next[key])) {
      (patch as Record<string, unknown>)[key] = next[key];
    }
  }
  return patch;
}

function buildActiveFilters(core: ManagerStudentsCoreState): StudentFilterParams {
  const filters: StudentFilterParams = {};
  if (core.filterCampusIndex > 0) {
    const campus = core.campuses[core.filterCampusIndex - 1];
    if (campus) {
      filters.campus_id = campus.id;
    }
  }
  if (core.filterGroupIndex > 0) {
    const group = core.filterGroups[core.filterGroupIndex - 1];
    if (group) {
      filters.care_group_id = group.id;
    }
  }
  if (core.filterClassIndex > 0) {
    const schoolClass = core.filterClasses[core.filterClassIndex - 1];
    if (schoolClass) {
      filters.school_class_id = schoolClass.id;
    }
  }

  if (core.statusFilter === "expiring_soon") {
    filters.expiring_soon = true;
  } else if (core.statusFilter !== "all") {
    filters.lifecycle_status = core.statusFilter as StudentLifecycleStatus;
  }
  return filters;
}

function decorateStudents(students: ReadonlyArray<StudentItem>): DecoratedManagerStudentItem[] {
  return (students || []).map((student) => ({
    ...student,
    avatar_char: (student.full_name || student.nickname || "学").slice(0, 1)
  }));
}

function validateStudentForm(core: ManagerStudentsCoreState): {
  valid: boolean;
  fieldErrors: Record<string, string>;
  drawerError: string;
  payload?: StudentUpsertPayload;
} {
  if (core.loadingFormOptions) {
    return {
      valid: false,
      fieldErrors: {},
      drawerError: "正在加载该校区的日校班级与晚托组，请稍候"
    };
  }

  const form = core.studentForm;
  const campus = core.campuses[form.campusIndex];
  const schoolClass = core.formClasses[form.classIndex];
  const careGroup = core.formGroups[form.groupIndex];
  const fieldErrors: Record<string, string> = {};

  if (!form.full_name.trim()) {
    fieldErrors.full_name = "请填写学员真实姓名";
  }
  if (!form.nickname.trim()) {
    fieldErrors.nickname = "请填写学员小名或昵称";
  }
  if (!schoolClass) {
    fieldErrors.school_class_id = "请先为该校区创建日校班级";
  }
  if (!careGroup) {
    fieldErrors.care_group_id = "请先为该校区创建晚托组";
  }
  if (!form.care_expires_on) {
    fieldErrors.care_expires_on = "请选择托管到期日";
  }

  // Defensive cross-campus mismatch guard (ADR-0008).
  if (
    campus &&
    ((schoolClass && schoolClass.campus_id !== campus.id) ||
      (careGroup && careGroup.campus_id !== campus.id))
  ) {
    return {
      valid: false,
      fieldErrors: {},
      drawerError: "所属校区选项尚未同步完成，请重新选择校区后再保存"
    };
  }

  if (Object.keys(fieldErrors).length > 0 || !campus || !schoolClass || !careGroup) {
    return { valid: false, fieldErrors, drawerError: "" };
  }

  return {
    valid: true,
    fieldErrors: {},
    drawerError: "",
    payload: {
      campus_id: campus.id,
      school_class_id: schoolClass.id,
      care_group_id: careGroup.id,
      full_name: form.full_name.trim(),
      nickname: form.nickname.trim(),
      grade: MANAGER_STUDENT_GRADE_VALUES[form.gradeIndex] || 1,
      care_expires_on: form.care_expires_on
    }
  };
}

// --- Imperative Shell ---

export function createManagerStudentsFlow(
  ports: {
    backend: ManagerStudentsBackendPort;
    feedback: ManagerStudentsFeedbackPort;
  },
  host: ManagerStudentsHost,
  options?: ManagerStudentsFlowOptions
): ManagerStudentsFlow {
  const defaultExpiryDate = options?.defaultExpiryDate ?? (() => addDaysIsoDate(30));

  const bootstrapGuard = new RequestGuard();
  const listController = new ScopedAsyncController();
  const formOptionsController = new ScopedAsyncController();

  let disposed = false;
  let hasBootstrapped = false;
  let lastRefreshNonce = 0;

  let core = createInitialCoreState(defaultExpiryDate());
  let view = projectView(core);

  // 读取最新 core 状态，供跨 commit()/await 后安全读取阶段，避免 TypeScript 沿用前置守卫对 core.phase 的 "idle" 窄化
  function getCore(): ManagerStudentsCoreState {
    return core;
  }

  function commit(nextCore: ManagerStudentsCoreState): void {
    core = nextCore;
    const nextView = projectView(nextCore);
    const patch = diffView(view, nextView);
    view = nextView;
    if (!disposed && Object.keys(patch).length > 0) {
      host.render(patch);
    }
  }

  function filterContextKey(): string {
    if (disposed) {
      return "";
    }
    const campusId =
      core.filterCampusIndex > 0 ? core.campuses[core.filterCampusIndex - 1]?.id || 0 : 0;
    const groupId =
      core.filterGroupIndex > 0 ? core.filterGroups[core.filterGroupIndex - 1]?.id || 0 : 0;
    const classId =
      core.filterClassIndex > 0 ? core.filterClasses[core.filterClassIndex - 1]?.id || 0 : 0;
    return `${campusId}:${groupId}:${classId}:${core.statusFilter}`;
  }

  function formOptionsContextKey(): string {
    return !disposed && core.drawerOpen && core.formCampusId > 0
      ? `${core.editingId}:${core.formCampusId}`
      : "";
  }

  async function fetchCampusOptions(campusId: number): Promise<{
    careGroups: CareGroupItem[];
    schoolClasses: SchoolClassItem[];
  }> {
    const [groupsRes, classesRes] = await Promise.all([
      ports.backend.fetchCareGroups(campusId),
      ports.backend.fetchSchoolClasses(campusId)
    ]);
    return {
      careGroups: groupsRes.care_groups || [],
      schoolClasses: classesRes.school_classes || []
    };
  }

  async function loadStudents(options?: { manageLoading?: boolean }): Promise<void> {
    if (disposed) {
      return;
    }
    const manageLoading = Boolean(options?.manageLoading);
    const filters = buildActiveFilters(core);

    await listController.run({
      getContextKey: filterContextKey,
      onStart: () => {
        commit({
          ...core,
          panelError: "",
          loading: manageLoading ? true : core.loading
        });
      },
      task: () => ports.backend.fetchManagerStudents(filters),
      onSuccess: (res) => {
        commit({
          ...core,
          students: decorateStudents(res.students || []),
          expiringSoonStudents: res.expiring_soon_students || [],
          summary: res.summary || { ...EMPTY_MANAGER_STUDENTS_SUMMARY },
          moreSheetVisible: false,
          activeMoreStudent: null
        });
      },
      onError: (error) => {
        commit({
          ...core,
          panelError: formatApiError(error, "加载学员数据失败，请稍后重试")
        });
      },
      onFinally: () => {
        if (manageLoading && core.loading) {
          commit({ ...core, loading: false });
        }
      }
    });
  }

  async function loadFilterOptionsAndStudents(campusId: number | null): Promise<void> {
    if (disposed) {
      return;
    }
    if (!campusId) {
      commit({
        ...core,
        filterGroups: [],
        filterClasses: [],
        groupFilterLabels: ["全部晚托组"],
        classFilterLabels: ["全部日校班级"],
        filterGroupIndex: 0,
        filterClassIndex: 0
      });
      await loadStudents();
      return;
    }

    // Clear stale Campus A group/class filters immediately while loading Campus B options.
    commit({
      ...core,
      filterGroups: [],
      filterClasses: [],
      groupFilterLabels: ["全部晚托组"],
      classFilterLabels: ["全部日校班级"],
      filterGroupIndex: 0,
      filterClassIndex: 0,
      panelError: ""
    });

    await listController.run({
      getContextKey: filterContextKey,
      task: async () => {
        const { careGroups, schoolClasses } = await fetchCampusOptions(campusId);
        const studentsRes = await ports.backend.fetchManagerStudents(
          buildActiveFilters({
            ...core,
            filterGroups: careGroups,
            filterClasses: schoolClasses,
            filterGroupIndex: 0,
            filterClassIndex: 0
          })
        );
        return { careGroups, schoolClasses, studentsRes };
      },
      onSuccess: ({ careGroups, schoolClasses, studentsRes }) => {
        commit({
          ...core,
          filterGroups: careGroups,
          filterClasses: schoolClasses,
          groupFilterLabels: ["全部晚托组", ...careGroups.map((g) => g.name)],
          classFilterLabels: ["全部日校班级", ...schoolClasses.map((sc) => sc.full_name)],
          filterGroupIndex: 0,
          filterClassIndex: 0,
          students: decorateStudents(studentsRes.students || []),
          expiringSoonStudents: studentsRes.expiring_soon_students || [],
          summary: studentsRes.summary || { ...EMPTY_MANAGER_STUDENTS_SUMMARY },
          moreSheetVisible: false,
          activeMoreStudent: null
        });
      },
      onError: (error) => {
        commit({
          ...core,
          panelError: formatApiError(error, "加载校区筛选选项失败，请稍后重试")
        });
      }
    });
  }

  // Loads Campus-scoped School Classes & Care Groups for the Student drawer with
  // immediate stale-option clearing and Campus-keyed concurrency protection.
  async function loadFormOptionsForCampus(
    campusId: number,
    selectedClassId: number | null,
    selectedGroupId: number | null
  ): Promise<void> {
    if (disposed || !campusId) {
      return;
    }
    commit({
      ...core,
      formCampusId: campusId,
      loadingFormOptions: true,
      formClasses: [],
      formClassLabels: [],
      formGroups: [],
      formGroupLabels: [],
      drawerError: "",
      studentForm: {
        ...core.studentForm,
        classIndex: 0,
        groupIndex: 0
      }
    });

    await formOptionsController.run({
      getContextKey: formOptionsContextKey,
      task: () => fetchCampusOptions(campusId),
      onSuccess: ({ careGroups, schoolClasses }) => {
        const classIdx = selectedClassId
          ? Math.max(0, schoolClasses.findIndex((c) => c.id === selectedClassId))
          : 0;
        const groupIdx = selectedGroupId
          ? Math.max(0, careGroups.findIndex((g) => g.id === selectedGroupId))
          : 0;

        commit({
          ...core,
          loadingFormOptions: false,
          formClasses: schoolClasses,
          formClassLabels: schoolClasses.map((c) => c.full_name),
          formGroups: careGroups,
          formGroupLabels: careGroups.map((g) => g.name),
          studentForm: {
            ...core.studentForm,
            classIndex: classIdx,
            groupIndex: groupIdx
          }
        });
      },
      onError: (error) => {
        commit({
          ...core,
          loadingFormOptions: false,
          drawerError: formatApiError(error, "加载该校区班级与晚托组失败，请重试")
        });
      },
      onFinally: () => {
        if (core.loadingFormOptions) {
          commit({ ...core, loadingFormOptions: false });
        }
      }
    });
  }

  async function bootstrap(): Promise<void> {
    if (disposed) {
      return;
    }
    const token = bootstrapGuard.next();
    commit({ ...core, loading: true, panelError: "" });

    try {
      const { campuses } = await ports.backend.fetchCampuses();
      if (disposed || !bootstrapGuard.isCurrent(token)) {
        return;
      }
      const list = campuses || [];
      const campusFilterLabels = ["全部校区", ...list.map((c) => c.name)];
      const nextFilterCampusIndex = list.length > 0 ? 1 : 0;

      commit({
        ...core,
        campuses: list,
        campusFilterLabels,
        formCampusLabels: list.map((c) => c.name),
        filterCampusIndex: nextFilterCampusIndex
      });

      hasBootstrapped = true;
      if (list.length > 0) {
        await loadFilterOptionsAndStudents(list[0].id);
      } else {
        await loadStudents();
      }
    } catch (error) {
      if (disposed || !bootstrapGuard.isCurrent(token)) {
        return;
      }
      commit({
        ...core,
        panelError: formatApiError(error, "加载学员数据失败，请稍后重试")
      });
    } finally {
      if (!disposed && bootstrapGuard.isCurrent(token) && core.loading) {
        commit({ ...core, loading: false });
      }
    }
  }

  // Preserves active Campus/Group/Class/Status filters on workspace foreground refresh.
  async function handleRefreshNonce(refreshNonce: number): Promise<void> {
    if (disposed || refreshNonce <= 0 || refreshNonce === lastRefreshNonce) {
      return;
    }
    lastRefreshNonce = refreshNonce;
    if (!hasBootstrapped || core.campuses.length === 0) {
      await bootstrap();
      return;
    }
    await loadStudents();
  }

  async function selectFilterCampus(index: number): Promise<void> {
    if (disposed) {
      return;
    }
    const campus = index > 0 ? core.campuses[index - 1] : null;
    commit({ ...core, filterCampusIndex: index });
    await loadFilterOptionsAndStudents(campus ? campus.id : null);
  }

  async function selectFilterGroup(index: number): Promise<void> {
    if (disposed) {
      return;
    }
    commit({ ...core, filterGroupIndex: index });
    await loadStudents();
  }

  async function selectFilterClass(index: number): Promise<void> {
    if (disposed) {
      return;
    }
    commit({ ...core, filterClassIndex: index });
    await loadStudents();
  }

  async function selectStatusFilter(key: ManagerStudentStatusFilterKey): Promise<void> {
    if (disposed || key === core.statusFilter) {
      return;
    }
    commit({ ...core, statusFilter: key });
    await loadStudents();
  }

  async function openCreateStudent(): Promise<void> {
    if (disposed) {
      return;
    }
    const defaultCampusIndex = core.filterCampusIndex > 0 ? core.filterCampusIndex - 1 : 0;
    const campus = core.campuses[defaultCampusIndex];
    if (!campus) {
      return;
    }

    commit({
      ...core,
      drawerOpen: true,
      editingId: 0,
      editingLifecycleStatus: "in_care",
      drawerError: "",
      fieldErrors: {},
      studentForm: {
        full_name: "",
        nickname: "",
        campusIndex: defaultCampusIndex,
        gradeIndex: 0,
        classIndex: 0,
        groupIndex: 0,
        care_expires_on: defaultExpiryDate()
      }
    });
    await loadFormOptionsForCampus(campus.id, null, null);
  }

  async function openEditStudent(studentId: number): Promise<void> {
    if (disposed || !studentId) {
      return;
    }
    const student = core.students.find((s) => s.id === studentId);
    if (!student) {
      return;
    }

    const campusIndex = Math.max(
      0,
      core.campuses.findIndex((c) => c.id === student.campus_id)
    );
    commit({
      ...core,
      drawerOpen: true,
      editingId: student.id,
      editingLifecycleStatus: student.lifecycle_status,
      drawerError: "",
      fieldErrors: {},
      studentForm: {
        full_name: student.full_name,
        nickname: student.nickname,
        campusIndex,
        gradeIndex: Math.max(0, MANAGER_STUDENT_GRADE_VALUES.indexOf(student.grade)),
        classIndex: 0,
        groupIndex: 0,
        care_expires_on: student.care_expires_on
      }
    });
    await loadFormOptionsForCampus(
      student.campus_id,
      student.school_class_id,
      student.care_group_id
    );
  }

  function closeDrawer(): void {
    if (disposed) {
      return;
    }
    formOptionsController.dispose();
    commit({
      ...core,
      drawerOpen: false,
      editingId: 0,
      formCampusId: 0,
      loadingFormOptions: false,
      drawerError: "",
      fieldErrors: {}
    });
  }

  function setFormTextField(field: "full_name" | "nickname", value: string): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      studentForm: {
        ...core.studentForm,
        [field]: value
      },
      drawerError: "",
      fieldErrors: {}
    });
  }

  async function selectFormCampus(index: number): Promise<void> {
    if (disposed) {
      return;
    }
    const campus = core.campuses[index];
    commit({
      ...core,
      studentForm: {
        ...core.studentForm,
        campusIndex: index,
        classIndex: 0,
        groupIndex: 0
      },
      fieldErrors: {},
      drawerError: ""
    });
    if (campus) {
      await loadFormOptionsForCampus(campus.id, null, null);
    }
  }

  function selectFormGrade(index: number): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      studentForm: {
        ...core.studentForm,
        gradeIndex: index
      }
    });
  }

  function selectFormClass(index: number): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      studentForm: {
        ...core.studentForm,
        classIndex: index
      },
      fieldErrors: {}
    });
  }

  function selectFormGroup(index: number): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      studentForm: {
        ...core.studentForm,
        groupIndex: index
      },
      fieldErrors: {}
    });
  }

  function setFormExpiresOn(dateStr: string): void {
    if (disposed) {
      return;
    }
    commit({
      ...core,
      studentForm: {
        ...core.studentForm,
        care_expires_on: dateStr
      },
      fieldErrors: {}
    });
  }

  async function submitStudent(): Promise<void> {
    if (disposed || core.phase !== "idle") {
      return;
    }
    const validation = validateStudentForm(core);
    if (!validation.valid || !validation.payload) {
      commit({
        ...core,
        fieldErrors: validation.fieldErrors,
        drawerError: validation.drawerError
      });
      return;
    }

    const editingId = core.editingId;
    const payload = validation.payload;
    commit({ ...core, phase: "submitting", drawerError: "", fieldErrors: {} });

    try {
      if (editingId) {
        await ports.backend.updateStudent(editingId, payload);
      } else {
        await ports.backend.createStudent(payload);
      }
      if (disposed) {
        return;
      }
      formOptionsController.dispose();
      commit({
        ...core,
        phase: "idle",
        drawerOpen: false,
        editingId: 0,
        formCampusId: 0,
        loadingFormOptions: false,
        drawerError: "",
        fieldErrors: {}
      });
      await loadStudents();
      if (!disposed) {
        ports.feedback.showToast("学员档案已保存");
      }
    } catch (error) {
      if (disposed) {
        return;
      }
      commit({
        ...core,
        phase: "idle",
        drawerError: formatApiError(error, "保存学员档案失败，请检查输入")
      });
    }
  }

  // Fast 1-tap +30d renewal guarded by single-flight ActivityPhase lock against double-taps.
  async function quickRenew(studentId: number): Promise<void> {
    if (disposed || !studentId || core.phase !== "idle") {
      return;
    }
    commit({ ...core, phase: "mutating", panelError: "" });
    try {
      await ports.backend.renewStudent(studentId, { extend_days: 30 });
      if (disposed) {
        return;
      }
      commit({ ...core, phase: "idle" });
      await loadStudents();
      if (!disposed) {
        ports.feedback.showToast("已续期 30 天并保持在托");
      }
    } catch (error) {
      if (disposed) {
        return;
      }
      commit({
        ...core,
        phase: "idle",
        panelError: formatApiError(error, "续期操作失败，请稍后重试")
      });
    }
  }

  async function invitePrimaryParent(studentId: number): Promise<void> {
    if (disposed || !studentId || core.phase !== "idle") {
      return;
    }
    commit({ ...core, phase: "mutating", panelError: "" });
    try {
      const { invitation } = await ports.backend.issuePrimaryParentInvitation(studentId);
      if (disposed) {
        return;
      }
      commit({ ...core, phase: "idle" });
      host.openShare(buildInvitationSharePayload(invitation));
    } catch (error) {
      if (disposed) {
        return;
      }
      commit({
        ...core,
        phase: "idle",
        panelError: formatApiError(error, "生成邀请卡片失败，请稍后重试")
      });
    }
  }

  async function archiveStudent(studentId: number): Promise<void> {
    if (disposed || !studentId || core.phase !== "idle") {
      return;
    }
    const student = core.students.find((s) => s.id === studentId);
    if (!student) {
      return;
    }

    commit({ ...core, phase: "prompting" });
    const confirmed = await ports.feedback.showConfirm({
      title: "确认归档学员",
      content: `确认将 ${student.full_name}（${student.nickname}）设为“已归档”吗？归档后不再出现在每日点名与到期提醒中。`,
      confirmText: "确认归档",
      destructive: true
    });
    if (disposed) {
      return;
    }
    if (!confirmed) {
      // 通过 getCore() 读取确认框返回后的最新状态，仅在仍处于 prompting 阶段时恢复 idle
      const latestAfterConfirm = getCore();
      if (latestAfterConfirm.phase === "prompting") {
        commit({ ...latestAfterConfirm, phase: "idle" });
      }
      return;
    }

    commit({ ...core, phase: "mutating", panelError: "" });
    try {
      await ports.backend.archiveStudent(studentId);
      if (disposed) {
        return;
      }
      commit({ ...core, phase: "idle" });
      await loadStudents();
      if (!disposed) {
        ports.feedback.showToast("学员已归档");
      }
    } catch (error) {
      if (disposed) {
        return;
      }
      commit({
        ...core,
        phase: "idle",
        panelError: formatApiError(error, "归档失败，请稍后重试")
      });
    }
  }

  function openMoreSheet(studentId: number): void {
    if (disposed || !studentId) {
      return;
    }
    const student = core.students.find((s) => s.id === studentId) || null;
    if (!student) {
      return;
    }
    commit({
      ...core,
      activeMoreStudent: student,
      moreSheetVisible: true
    });
  }

  function closeMoreSheet(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, moreSheetVisible: false });
  }

  function openRedeemModal(studentId: number, studentName: string): void {
    if (disposed || !studentId) {
      return;
    }
    commit({
      ...core,
      redeemStudentId: studentId,
      redeemStudentName: studentName,
      redeemModalVisible: true
    });
  }

  function closeRedeemModal(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, redeemModalVisible: false });
  }

  function openGrowthDrawer(studentId: number, studentName: string): void {
    if (disposed || !studentId) {
      return;
    }
    commit({
      ...core,
      growthStudentId: studentId,
      growthStudentName: studentName,
      growthDrawerVisible: true
    });
  }

  function closeGrowthDrawer(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, growthDrawerVisible: false });
  }

  function openProfileDrawer(studentId: number, studentName: string): void {
    if (disposed || !studentId) {
      return;
    }
    commit({
      ...core,
      profileStudentId: studentId,
      profileStudentName: studentName,
      profileDrawerVisible: true
    });
  }

  function closeProfileDrawer(): void {
    if (disposed) {
      return;
    }
    commit({ ...core, profileDrawerVisible: false });
  }

  async function handleMoreAction(action: ManagerStudentMoreAction): Promise<void> {
    const student = core.activeMoreStudent;
    if (disposed || !student) {
      return;
    }
    commit({ ...core, moreSheetVisible: false });

    if (action === "invite") {
      await invitePrimaryParent(student.id);
      return;
    }
    if (action === "redeem") {
      openRedeemModal(student.id, student.nickname);
      return;
    }
    if (action === "growth") {
      openGrowthDrawer(student.id, student.nickname);
      return;
    }
    if (action === "profile") {
      openProfileDrawer(student.id, student.nickname);
      return;
    }
    if (action === "edit") {
      await openEditStudent(student.id);
      return;
    }
    if (action === "archive") {
      await archiveStudent(student.id);
    }
  }

  async function reloadStudents(): Promise<void> {
    await loadStudents();
  }

  function dispose(): void {
    disposed = true;
    bootstrapGuard.invalidate();
    listController.dispose();
    formOptionsController.dispose();
  }

  return {
    getState: () => view,
    bootstrap,
    handleRefreshNonce,
    selectFilterCampus,
    selectFilterGroup,
    selectFilterClass,
    selectStatusFilter,
    openCreateStudent,
    openEditStudent,
    closeDrawer,
    setFormTextField,
    selectFormCampus,
    selectFormGrade,
    selectFormClass,
    selectFormGroup,
    setFormExpiresOn,
    submitStudent,
    quickRenew,
    invitePrimaryParent,
    archiveStudent,
    openMoreSheet,
    closeMoreSheet,
    handleMoreAction,
    openRedeemModal,
    closeRedeemModal,
    openGrowthDrawer,
    closeGrowthDrawer,
    openProfileDrawer,
    closeProfileDrawer,
    reloadStudents,
    dispose
  };
}
