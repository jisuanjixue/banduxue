// Pure TypeScript Manager Organization & Tutor Whitelist state-flow module.
// Owns campus/school-class/care-group/tutor-assignment loading, independent RequestGuards
// for campus switching and tutor-drawer group pickers, 4 drawer forms with validation,
// and submitting mutexes with zero direct wx.* or ApiClient imports.

import {
  CampusItem,
  CampusStatus,
  CareGroupItem,
  SchoolClassItem,
  TutorAssignmentItem
} from "../types/organization";
import { formatApiError, RequestGuard } from "../utils/request-guard";

export type OrgDrawerType = "" | "campus" | "school_class" | "care_group" | "tutor";
export type OrgSectionTab = "campus" | "tutors" | "incentives";

export interface TutorAssignmentView extends TutorAssignmentItem {
  isManagerDualRole: boolean;
}

export interface LeadTutorChoice {
  userId: number | null;
  label: string;
}

export interface GroupChoice {
  groupId: number | null;
  label: string;
}

export interface CampusFormState {
  name: string;
  address: string;
  contact_phone: string;
  statusIndex: number;
}

export interface SchoolClassFormState {
  school_name: string;
  gradeIndex: number;
  class_number: string;
}

export interface CareGroupFormState {
  name: string;
  grade_band_description: string;
  leadTutorIndex: number;
}

export interface TutorFormState {
  tutor_name: string;
  phone_number: string;
  campusIndex: number;
  careGroupIndex: number;
}

export interface ManagerOrgViewState {
  activeSection: OrgSectionTab;
  loading: boolean;
  submitting: boolean;
  panelError: string;
  campuses: CampusItem[];
  selectedCampusId: number;
  schoolClasses: SchoolClassItem[];
  careGroups: CareGroupItem[];
  tutorAssignments: TutorAssignmentView[];

  drawerType: OrgDrawerType;
  drawerTitle: string;
  editingId: number;
  drawerError: string;
  fieldErrors: Record<string, string>;

  campusStatusLabels: string[];
  gradeLabels: string[];
  leadTutorChoices: LeadTutorChoice[];
  leadTutorLabels: string[];
  campusPickerLabels: string[];
  tutorGroupChoices: GroupChoice[];
  tutorGroupPickerLabels: string[];

  campusForm: CampusFormState;
  schoolClassForm: SchoolClassFormState;
  careGroupForm: CareGroupFormState;
  tutorForm: TutorFormState;
}

export interface ManagerOrgBackendPort {
  fetchCampuses(): Promise<{ campuses: CampusItem[] }>;
  fetchSchoolClasses(campusId: number): Promise<{ school_classes: SchoolClassItem[] }>;
  fetchCareGroups(campusId: number): Promise<{ care_groups: CareGroupItem[] }>;
  fetchTutorAssignments(campusId: number): Promise<{ tutor_assignments: TutorAssignmentItem[] }>;
  createCampus(payload: {
    name: string;
    address: string;
    contact_phone: string;
    status: CampusStatus;
  }): Promise<{ campus: CampusItem }>;
  updateCampus(
    id: number,
    payload: {
      name: string;
      address: string;
      contact_phone: string;
      status: CampusStatus;
    }
  ): Promise<{ campus: CampusItem }>;
  createSchoolClass(
    campusId: number,
    payload: { school_name: string; grade: number; class_number: number }
  ): Promise<unknown>;
  updateSchoolClass(
    id: number,
    payload: { school_name: string; grade: number; class_number: number }
  ): Promise<unknown>;
  createCareGroup(
    campusId: number,
    payload: { name: string; grade_band_description: string; lead_tutor_user_id: number | null }
  ): Promise<unknown>;
  updateCareGroup(
    id: number,
    payload: { name: string; grade_band_description: string; lead_tutor_user_id: number | null }
  ): Promise<unknown>;
  createTutorAssignment(payload: {
    tutor_name: string;
    phone_number: string;
    campus_id: number;
    care_group_id: number | null;
  }): Promise<unknown>;
  updateTutorAssignment(
    id: number,
    payload: Partial<{
      tutor_name: string;
      phone_number: string;
      campus_id: number;
      care_group_id: number | null;
      active: boolean;
    }>
  ): Promise<unknown>;
}

export interface ManagerOrgDeps {
  backend: ManagerOrgBackendPort;
  showToast(title: string): void;
}

export interface ManagerOrgSink {
  render(patch: Partial<ManagerOrgViewState>): void;
  notifySessionChanged(): void;
}

export interface ManagerOrgFlow {
  getState(): ManagerOrgViewState;
  dispose(): void;
  switchSection(section: string): void;
  loadAll(preferredCampusId?: number): Promise<void>;
  selectCampus(campusId: number): Promise<void>;
  closeDrawer(): void;
  setFormField(formName: string, field: string, value: string): void;
  setCampusStatusIndex(index: number): void;
  setGradeIndex(index: number): void;
  setLeadTutorIndex(index: number): void;
  selectTutorCampusIndex(index: number): Promise<void>;
  setTutorGroupIndex(index: number): void;
  openCreateCampus(): void;
  openEditCampus(id: number): void;
  openCreateSchoolClass(): void;
  openEditSchoolClass(id: number): void;
  openCreateCareGroup(): void;
  openEditCareGroup(id: number): void;
  openCreateTutor(): Promise<void>;
  openEditTutor(id: number): Promise<void>;
  toggleTutorActive(id: number): Promise<void>;
  submitDrawer(): Promise<void>;
}

const CAMPUS_STATUS_VALUES: CampusStatus[] = ["open", "closed"];
const CAMPUS_STATUS_LABELS = ["营业中", "暂停营业"];
const GRADE_VALUES = [1, 2, 3, 4, 5, 6];
const GRADE_LABELS = ["1 年级", "2 年级", "3 年级", "4 年级", "5 年级", "6 年级"];

function createInitialState(): ManagerOrgViewState {
  return {
    activeSection: "campus",
    loading: false,
    submitting: false,
    panelError: "",
    campuses: [],
    selectedCampusId: 0,
    schoolClasses: [],
    careGroups: [],
    tutorAssignments: [],

    drawerType: "",
    drawerTitle: "",
    editingId: 0,
    drawerError: "",
    fieldErrors: {},

    campusStatusLabels: CAMPUS_STATUS_LABELS,
    gradeLabels: GRADE_LABELS,
    leadTutorChoices: [],
    leadTutorLabels: [],
    campusPickerLabels: [],
    tutorGroupChoices: [],
    tutorGroupPickerLabels: [],

    campusForm: {
      name: "",
      address: "",
      contact_phone: "",
      statusIndex: 0
    },
    schoolClassForm: {
      school_name: "",
      gradeIndex: 0,
      class_number: "1"
    },
    careGroupForm: {
      name: "",
      grade_band_description: "",
      leadTutorIndex: 0
    },
    tutorForm: {
      tutor_name: "",
      phone_number: "",
      campusIndex: 0,
      careGroupIndex: 0
    }
  };
}

export function createManagerOrgFlow(
  deps: ManagerOrgDeps,
  sink: ManagerOrgSink
): ManagerOrgFlow {
  let state: ManagerOrgViewState = createInitialState();
  // Independent request guards prevent rapid campus switches and tutor-drawer
  // campus changes from overwriting newer state with out-of-order responses.
  const orgGuard = new RequestGuard();
  const tutorGroupGuard = new RequestGuard();
  let disposed = false;

  function patch(next: Partial<ManagerOrgViewState>): void {
    if (disposed) {
      return;
    }
    state = { ...state, ...next };
    sink.render(next);
  }

  function buildLeadTutorChoices(currentLeadId: number | null): {
    choices: LeadTutorChoice[];
    selectedIndex: number;
  } {
    const choices: LeadTutorChoice[] = [{ userId: null, label: "暂不指派主教老师" }];
    state.tutorAssignments
      .filter((t) => t.active)
      .forEach((t) => {
        choices.push({ userId: t.user_id, label: `${t.tutor_name}（${t.masked_phone}）` });
      });
    const selectedIndex = Math.max(
      0,
      choices.findIndex((c) => c.userId === currentLeadId)
    );
    return { choices, selectedIndex };
  }

  async function loadCampusDetailsWithToken(campusId: number, token: number): Promise<void> {
    const [classesRes, groupsRes, tutorsRes] = await Promise.all([
      deps.backend.fetchSchoolClasses(campusId),
      deps.backend.fetchCareGroups(campusId),
      deps.backend.fetchTutorAssignments(campusId)
    ]);

    if (disposed || !orgGuard.isCurrent(token) || state.selectedCampusId !== campusId) {
      return;
    }

    const tutors: TutorAssignmentView[] = tutorsRes.tutor_assignments.map((t) => ({
      ...t,
      isManagerDualRole: t.user_roles.includes("manager")
    }));

    patch({
      schoolClasses: classesRes.school_classes,
      careGroups: groupsRes.care_groups,
      tutorAssignments: tutors
    });
  }

  async function loadAll(preferredCampusId?: number): Promise<void> {
    if (disposed) {
      return;
    }
    const token = orgGuard.next();
    patch({ loading: true, panelError: "" });
    try {
      const { campuses } = await deps.backend.fetchCampuses();
      if (disposed || !orgGuard.isCurrent(token)) {
        return;
      }

      const existingId = preferredCampusId || state.selectedCampusId;
      const selected =
        campuses.find((c) => c.id === existingId)?.id || (campuses[0] ? campuses[0].id : 0);

      patch({
        campuses,
        selectedCampusId: selected,
        campusPickerLabels: campuses.map((c) => c.name)
      });

      if (selected) {
        await loadCampusDetailsWithToken(selected, token);
      } else {
        patch({ schoolClasses: [], careGroups: [], tutorAssignments: [] });
      }
    } catch (error) {
      if (!disposed && orgGuard.isCurrent(token)) {
        patch({
          panelError: formatApiError(error, "加载校区组织数据失败，请稍后重试")
        });
      }
    } finally {
      if (!disposed && orgGuard.isCurrent(token)) {
        patch({ loading: false });
      }
    }
  }

  async function refreshTutorGroupChoices(
    campusId: number,
    currentGroupId: number | null
  ): Promise<void> {
    const token = tutorGroupGuard.next();
    try {
      const res = await deps.backend.fetchCareGroups(campusId);
      if (disposed || !tutorGroupGuard.isCurrent(token) || state.drawerType !== "tutor") {
        return;
      }
      const choices: GroupChoice[] = [{ groupId: null, label: "暂不指定晚托组" }];
      res.care_groups.forEach((g) => {
        choices.push({ groupId: g.id, label: g.name });
      });
      const idx = Math.max(
        0,
        choices.findIndex((c) => c.groupId === currentGroupId)
      );
      patch({
        tutorGroupChoices: choices,
        tutorGroupPickerLabels: choices.map((c) => c.label),
        tutorForm: { ...state.tutorForm, careGroupIndex: idx }
      });
    } catch (error) {
      if (!disposed && tutorGroupGuard.isCurrent(token)) {
        patch({
          drawerError: formatApiError(error, "加载该校区晚托组列表失败，请稍后重试")
        });
      }
    }
  }

  function closeDrawer(): void {
    tutorGroupGuard.invalidate();
    patch({ drawerType: "", editingId: 0, drawerError: "", fieldErrors: {} });
  }

  return {
    getState() {
      return state;
    },

    dispose() {
      disposed = true;
      orgGuard.invalidate();
      tutorGroupGuard.invalidate();
    },

    switchSection(section: string) {
      if (section === "campus" || section === "tutors" || section === "incentives") {
        patch({ activeSection: section });
      }
    },

    loadAll,

    async selectCampus(campusId: number) {
      if (!campusId || campusId === state.selectedCampusId || disposed) {
        return;
      }
      const token = orgGuard.next();
      patch({ selectedCampusId: campusId, panelError: "", loading: true });
      try {
        await loadCampusDetailsWithToken(campusId, token);
      } catch (error) {
        if (!disposed && orgGuard.isCurrent(token)) {
          patch({
            panelError: formatApiError(error, "切换校区数据加载失败")
          });
        }
      } finally {
        if (!disposed && orgGuard.isCurrent(token)) {
          patch({ loading: false });
        }
      }
    },

    closeDrawer,

    setFormField(formName: string, field: string, value: string) {
      if (!formName || !field) {
        return;
      }
      if (formName === "campusForm") {
        patch({
          campusForm: { ...state.campusForm, [field]: value },
          drawerError: "",
          fieldErrors: {}
        });
      } else if (formName === "schoolClassForm") {
        patch({
          schoolClassForm: { ...state.schoolClassForm, [field]: value },
          drawerError: "",
          fieldErrors: {}
        });
      } else if (formName === "careGroupForm") {
        patch({
          careGroupForm: { ...state.careGroupForm, [field]: value },
          drawerError: "",
          fieldErrors: {}
        });
      } else if (formName === "tutorForm") {
        patch({
          tutorForm: { ...state.tutorForm, [field]: value },
          drawerError: "",
          fieldErrors: {}
        });
      }
    },

    setCampusStatusIndex(index: number) {
      patch({ campusForm: { ...state.campusForm, statusIndex: index } });
    },

    setGradeIndex(index: number) {
      patch({ schoolClassForm: { ...state.schoolClassForm, gradeIndex: index } });
    },

    setLeadTutorIndex(index: number) {
      patch({ careGroupForm: { ...state.careGroupForm, leadTutorIndex: index } });
    },

    async selectTutorCampusIndex(index: number) {
      const targetCampus = state.campuses[index];
      patch({
        tutorForm: {
          ...state.tutorForm,
          campusIndex: index,
          careGroupIndex: 0
        }
      });
      if (targetCampus) {
        await refreshTutorGroupChoices(targetCampus.id, null);
      }
    },

    setTutorGroupIndex(index: number) {
      patch({ tutorForm: { ...state.tutorForm, careGroupIndex: index } });
    },

    openCreateCampus() {
      patch({
        drawerType: "campus",
        drawerTitle: "新增校区",
        editingId: 0,
        drawerError: "",
        fieldErrors: {},
        campusForm: { name: "", address: "", contact_phone: "", statusIndex: 0 }
      });
    },

    openEditCampus(id: number) {
      const campus = state.campuses.find((c) => c.id === id);
      if (!campus) {
        return;
      }
      const statusIndex = Math.max(0, CAMPUS_STATUS_VALUES.indexOf(campus.status));
      patch({
        drawerType: "campus",
        drawerTitle: "编辑校区信息",
        editingId: campus.id,
        drawerError: "",
        fieldErrors: {},
        campusForm: {
          name: campus.name,
          address: campus.address,
          contact_phone: campus.contact_phone,
          statusIndex
        }
      });
    },

    openCreateSchoolClass() {
      patch({
        drawerType: "school_class",
        drawerTitle: "新增日校班级",
        editingId: 0,
        drawerError: "",
        fieldErrors: {},
        schoolClassForm: { school_name: "", gradeIndex: 0, class_number: "1" }
      });
    },

    openEditSchoolClass(id: number) {
      const item = state.schoolClasses.find((sc) => sc.id === id);
      if (!item) {
        return;
      }
      patch({
        drawerType: "school_class",
        drawerTitle: "编辑日校班级",
        editingId: item.id,
        drawerError: "",
        fieldErrors: {},
        schoolClassForm: {
          school_name: item.school_name,
          gradeIndex: Math.max(0, GRADE_VALUES.indexOf(item.grade)),
          class_number: String(item.class_number)
        }
      });
    },

    openCreateCareGroup() {
      const { choices } = buildLeadTutorChoices(null);
      patch({
        drawerType: "care_group",
        drawerTitle: "新增晚托组",
        editingId: 0,
        drawerError: "",
        fieldErrors: {},
        leadTutorChoices: choices,
        leadTutorLabels: choices.map((c) => c.label),
        careGroupForm: { name: "", grade_band_description: "", leadTutorIndex: 0 }
      });
    },

    openEditCareGroup(id: number) {
      const group = state.careGroups.find((g) => g.id === id);
      if (!group) {
        return;
      }
      const { choices, selectedIndex } = buildLeadTutorChoices(group.lead_tutor_user_id);
      patch({
        drawerType: "care_group",
        drawerTitle: "编辑晚托组",
        editingId: group.id,
        drawerError: "",
        fieldErrors: {},
        leadTutorChoices: choices,
        leadTutorLabels: choices.map((c) => c.label),
        careGroupForm: {
          name: group.name,
          grade_band_description: group.grade_band_description,
          leadTutorIndex: selectedIndex
        }
      });
    },

    async openCreateTutor() {
      const campusIndex = Math.max(
        0,
        state.campuses.findIndex((c) => c.id === state.selectedCampusId)
      );
      patch({
        drawerType: "tutor",
        drawerTitle: "新增辅导老师白名单",
        editingId: 0,
        drawerError: "",
        fieldErrors: {},
        tutorForm: {
          tutor_name: "",
          phone_number: "",
          campusIndex,
          careGroupIndex: 0
        }
      });
      if (state.selectedCampusId) {
        await refreshTutorGroupChoices(state.selectedCampusId, null);
      }
    },

    async openEditTutor(id: number) {
      const item = state.tutorAssignments.find((t) => t.id === id);
      if (!item) {
        return;
      }
      const campusIndex = Math.max(
        0,
        state.campuses.findIndex((c) => c.id === item.campus_id)
      );
      patch({
        drawerType: "tutor",
        drawerTitle: "修改辅导老师分配",
        editingId: item.id,
        drawerError: "",
        fieldErrors: {},
        tutorForm: {
          tutor_name: item.tutor_name,
          phone_number: item.phone_number,
          campusIndex,
          careGroupIndex: 0
        }
      });
      await refreshTutorGroupChoices(item.campus_id, item.care_group_id);
    },

    async toggleTutorActive(id: number) {
      const item = state.tutorAssignments.find((t) => t.id === id);
      if (!item || state.submitting || disposed) {
        return;
      }
      const targetCampusId = state.selectedCampusId;
      patch({ submitting: true, panelError: "" });
      try {
        await deps.backend.updateTutorAssignment(item.id, { active: !item.active });
        if (disposed) {
          return;
        }
        deps.showToast(item.active ? "已停用该老师授权" : "已启用该老师授权");
        if (state.selectedCampusId === targetCampusId && targetCampusId > 0) {
          const token = orgGuard.next();
          await loadCampusDetailsWithToken(targetCampusId, token);
        }
        sink.notifySessionChanged();
      } catch (error) {
        if (!disposed) {
          patch({
            panelError: formatApiError(error, "状态更新失败，请稍后重试")
          });
        }
      } finally {
        if (!disposed) {
          patch({ submitting: false });
        }
      }
    },

    async submitDrawer() {
      if (state.submitting || disposed) {
        return;
      }
      patch({ submitting: true, drawerError: "", fieldErrors: {} });

      try {
        const { drawerType, editingId, selectedCampusId } = state;

        if (drawerType === "campus") {
          const form = state.campusForm;
          if (!form.name.trim()) {
            patch({ fieldErrors: { campus_name: "请填写校区名称" } });
            return;
          }
          const payload = {
            name: form.name.trim(),
            address: form.address.trim(),
            contact_phone: form.contact_phone.trim(),
            status: CAMPUS_STATUS_VALUES[form.statusIndex] || "open"
          };
          const res = editingId
            ? await deps.backend.updateCampus(editingId, payload)
            : await deps.backend.createCampus(payload);
          if (disposed) {
            return;
          }
          closeDrawer();
          await loadAll(res.campus.id);
        } else if (drawerType === "school_class") {
          const form = state.schoolClassForm;
          const classNumber = Number(form.class_number);
          const errors: Record<string, string> = {};
          if (!form.school_name.trim()) {
            errors.school_name = "请填写小学名称";
          }
          if (!Number.isInteger(classNumber) || classNumber <= 0) {
            errors.class_number = "请填写大于 0 的整数班号";
          }
          if (Object.keys(errors).length > 0) {
            patch({ fieldErrors: errors });
            return;
          }
          const payload = {
            school_name: form.school_name.trim(),
            grade: GRADE_VALUES[form.gradeIndex] || 1,
            class_number: classNumber
          };
          if (editingId) {
            await deps.backend.updateSchoolClass(editingId, payload);
          } else {
            await deps.backend.createSchoolClass(selectedCampusId, payload);
          }
          if (disposed) {
            return;
          }
          closeDrawer();
          if (state.selectedCampusId === selectedCampusId && selectedCampusId > 0) {
            const token = orgGuard.next();
            await loadCampusDetailsWithToken(selectedCampusId, token);
          }
        } else if (drawerType === "care_group") {
          const form = state.careGroupForm;
          if (!form.name.trim()) {
            patch({ fieldErrors: { care_group_name: "请填写晚托组名称" } });
            return;
          }
          const leadChoice = state.leadTutorChoices[form.leadTutorIndex];
          const payload = {
            name: form.name.trim(),
            grade_band_description: form.grade_band_description.trim(),
            lead_tutor_user_id: leadChoice ? leadChoice.userId : null
          };
          if (editingId) {
            await deps.backend.updateCareGroup(editingId, payload);
          } else {
            await deps.backend.createCareGroup(selectedCampusId, payload);
          }
          if (disposed) {
            return;
          }
          closeDrawer();
          if (state.selectedCampusId === selectedCampusId && selectedCampusId > 0) {
            const token = orgGuard.next();
            await loadCampusDetailsWithToken(selectedCampusId, token);
          }
        } else if (drawerType === "tutor") {
          const form = state.tutorForm;
          const campus = state.campuses[form.campusIndex];
          const groupChoice = state.tutorGroupChoices[form.careGroupIndex];
          const errors: Record<string, string> = {};
          if (!form.tutor_name.trim()) {
            errors.tutor_name = "请填写辅导老师姓名";
          }
          if (!/^1\d{10}$/.test(form.phone_number.trim())) {
            errors.phone_number = "请填写有效 11 位大陆手机号";
          }
          if (Object.keys(errors).length > 0) {
            patch({ fieldErrors: errors });
            return;
          }
          if (!campus) {
            patch({ drawerError: "请先选择所属校区" });
            return;
          }
          const payload = {
            tutor_name: form.tutor_name.trim(),
            phone_number: form.phone_number.trim(),
            campus_id: campus.id,
            care_group_id: groupChoice ? groupChoice.groupId : null
          };
          if (editingId) {
            await deps.backend.updateTutorAssignment(editingId, payload);
          } else {
            await deps.backend.createTutorAssignment(payload);
          }
          if (disposed) {
            return;
          }
          closeDrawer();
          await loadAll(campus.id);
          sink.notifySessionChanged();
        } else {
          return;
        }

        if (!disposed) {
          deps.showToast("已保存");
        }
      } catch (error) {
        if (!disposed) {
          patch({
            drawerError: formatApiError(error, "保存失败，请检查输入后重试")
          });
        }
      } finally {
        if (!disposed) {
          patch({ submitting: false });
        }
      }
    }
  };
}
