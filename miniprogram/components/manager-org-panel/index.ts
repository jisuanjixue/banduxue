import { ApiClient, ApiRequestError } from "../../services/api";
import {
  CampusItem,
  CampusStatus,
  CareGroupItem,
  SchoolClassItem,
  TutorAssignmentItem
} from "../../types/organization";

type DrawerType = "" | "campus" | "school_class" | "care_group" | "tutor";
type OrgSectionTab = "campus" | "tutors" | "incentives";

interface TutorAssignmentView extends TutorAssignmentItem {
  isManagerDualRole: boolean;
}

interface LeadTutorChoice {
  userId: number | null;
  label: string;
}

interface GroupChoice {
  groupId: number | null;
  label: string;
}

const CAMPUS_STATUS_VALUES: CampusStatus[] = ["open", "closed"];
const CAMPUS_STATUS_LABELS = ["营业中", "暂停营业"];
const GRADE_VALUES = [1, 2, 3, 4, 5, 6];
const GRADE_LABELS = ["1 年级", "2 年级", "3 年级", "4 年级", "5 年级", "6 年级"];

Component({
  data: {
    activeSection: "campus" as OrgSectionTab,
    loading: false,
    submitting: false,
    panelError: "",
    campuses: [] as CampusItem[],
    selectedCampusId: 0,
    schoolClasses: [] as SchoolClassItem[],
    careGroups: [] as CareGroupItem[],
    tutorAssignments: [] as TutorAssignmentView[],

    drawerType: "" as DrawerType,
    drawerTitle: "",
    editingId: 0,
    drawerError: "",
    fieldErrors: {} as Record<string, string>,

    campusStatusLabels: CAMPUS_STATUS_LABELS,
    gradeLabels: GRADE_LABELS,
    leadTutorChoices: [] as LeadTutorChoice[],
    leadTutorLabels: [] as string[],
    campusPickerLabels: [] as string[],
    tutorGroupChoices: [] as GroupChoice[],
    tutorGroupPickerLabels: [] as string[],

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
  },

  lifetimes: {
    attached() {
      this.loadAllOrganizationData();
    }
  },

  methods: {
    onSwitchSection(event: WechatMiniprogram.TouchEvent) {
      const section = String(event.currentTarget.dataset.section || "");
      if (section === "campus" || section === "tutors" || section === "incentives") {
        this.setData({ activeSection: section });
      }
    },

    async loadAllOrganizationData(preferredCampusId?: number) {
      this.setData({ loading: true, panelError: "" });
      try {
        const { campuses } = await ApiClient.fetchCampuses();
        const existingId = preferredCampusId || this.data.selectedCampusId;
        const selected =
          campuses.find((c) => c.id === existingId)?.id || (campuses[0] ? campuses[0].id : 0);

        this.setData({
          campuses,
          selectedCampusId: selected,
          campusPickerLabels: campuses.map((c) => c.name)
        });

        if (selected) {
          await this.loadCampusDetails(selected);
        } else {
          this.setData({ schoolClasses: [], careGroups: [], tutorAssignments: [] });
        }
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "加载校区组织数据失败，请稍后重试";
        this.setData({ panelError: message });
      } finally {
        this.setData({ loading: false });
      }
    },

    async loadCampusDetails(campusId: number) {
      const [classesRes, groupsRes, tutorsRes] = await Promise.all([
        ApiClient.fetchSchoolClasses(campusId),
        ApiClient.fetchCareGroups(campusId),
        ApiClient.fetchTutorAssignments(campusId)
      ]);

      const tutors: TutorAssignmentView[] = tutorsRes.tutor_assignments.map((t) => ({
        ...t,
        isManagerDualRole: t.user_roles.includes("manager")
      }));

      this.setData({
        schoolClasses: classesRes.school_classes,
        careGroups: groupsRes.care_groups,
        tutorAssignments: tutors
      });
    },

    async onSelectCampus(event: WechatMiniprogram.TouchEvent) {
      const campusId = Number(event.currentTarget.dataset.id || 0);
      if (!campusId || campusId === this.data.selectedCampusId) {
        return;
      }
      this.setData({ selectedCampusId: campusId, panelError: "" });
      try {
        await this.loadCampusDetails(campusId);
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "切换校区数据加载失败";
        this.setData({ panelError: message });
      }
    },

    onCloseDrawer() {
      this.setData({ drawerType: "", editingId: 0, drawerError: "", fieldErrors: {} });
    },

    onFormInput(event: WechatMiniprogram.Input) {
      const formName = String(event.currentTarget.dataset.form || "");
      const field = String(event.currentTarget.dataset.field || "");
      if (!formName || !field) {
        return;
      }
      this.setData({
        [`${formName}.${field}`]: event.detail.value,
        drawerError: "",
        fieldErrors: {}
      });
    },

    onCampusStatusChange(event: WechatMiniprogram.PickerChange) {
      this.setData({ "campusForm.statusIndex": Number(event.detail.value || 0) });
    },

    onGradeChange(event: WechatMiniprogram.PickerChange) {
      this.setData({ "schoolClassForm.gradeIndex": Number(event.detail.value || 0) });
    },

    onLeadTutorChange(event: WechatMiniprogram.PickerChange) {
      this.setData({ "careGroupForm.leadTutorIndex": Number(event.detail.value || 0) });
    },

    async onTutorCampusChange(event: WechatMiniprogram.PickerChange) {
      const campusIndex = Number(event.detail.value || 0);
      const targetCampus = this.data.campuses[campusIndex];
      this.setData({
        "tutorForm.campusIndex": campusIndex,
        "tutorForm.careGroupIndex": 0
      });
      if (targetCampus) {
        await this.refreshTutorGroupChoices(targetCampus.id, null);
      }
    },

    onTutorGroupChange(event: WechatMiniprogram.PickerChange) {
      this.setData({ "tutorForm.careGroupIndex": Number(event.detail.value || 0) });
    },

    onOpenCreateCampus() {
      this.setData({
        drawerType: "campus",
        drawerTitle: "新增校区",
        editingId: 0,
        drawerError: "",
        campusForm: { name: "", address: "", contact_phone: "", statusIndex: 0 }
      });
    },

    onOpenEditCampus(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const campus = this.data.campuses.find((c) => c.id === id);
      if (!campus) {
        return;
      }
      const statusIndex = Math.max(0, CAMPUS_STATUS_VALUES.indexOf(campus.status));
      this.setData({
        drawerType: "campus",
        drawerTitle: "编辑校区信息",
        editingId: campus.id,
        drawerError: "",
        campusForm: {
          name: campus.name,
          address: campus.address,
          contact_phone: campus.contact_phone,
          statusIndex
        }
      });
    },

    onOpenCreateSchoolClass() {
      this.setData({
        drawerType: "school_class",
        drawerTitle: "新增日校班级",
        editingId: 0,
        drawerError: "",
        schoolClassForm: { school_name: "", gradeIndex: 0, class_number: "1" }
      });
    },

    onOpenEditSchoolClass(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.schoolClasses.find((sc) => sc.id === id);
      if (!item) {
        return;
      }
      this.setData({
        drawerType: "school_class",
        drawerTitle: "编辑日校班级",
        editingId: item.id,
        drawerError: "",
        schoolClassForm: {
          school_name: item.school_name,
          gradeIndex: Math.max(0, GRADE_VALUES.indexOf(item.grade)),
          class_number: String(item.class_number)
        }
      });
    },

    buildLeadTutorChoices(currentLeadId: number | null): {
      choices: LeadTutorChoice[];
      selectedIndex: number;
    } {
      const choices: LeadTutorChoice[] = [{ userId: null, label: "暂不指派主教老师" }];
      this.data.tutorAssignments
        .filter((t) => t.active)
        .forEach((t) => {
          choices.push({ userId: t.user_id, label: `${t.tutor_name}（${t.masked_phone}）` });
        });
      const idx = Math.max(
        0,
        choices.findIndex((c) => c.userId === currentLeadId)
      );
      return { choices, selectedIndex: idx };
    },

    onOpenCreateCareGroup() {
      const { choices } = this.buildLeadTutorChoices(null);
      this.setData({
        drawerType: "care_group",
        drawerTitle: "新增晚托组",
        editingId: 0,
        drawerError: "",
        leadTutorChoices: choices,
        leadTutorLabels: choices.map((c) => c.label),
        careGroupForm: { name: "", grade_band_description: "", leadTutorIndex: 0 }
      });
    },

    onOpenEditCareGroup(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const group = this.data.careGroups.find((g) => g.id === id);
      if (!group) {
        return;
      }
      const { choices, selectedIndex } = this.buildLeadTutorChoices(group.lead_tutor_user_id);
      this.setData({
        drawerType: "care_group",
        drawerTitle: "编辑晚托组",
        editingId: group.id,
        drawerError: "",
        leadTutorChoices: choices,
        leadTutorLabels: choices.map((c) => c.label),
        careGroupForm: {
          name: group.name,
          grade_band_description: group.grade_band_description,
          leadTutorIndex: selectedIndex
        }
      });
    },

    async refreshTutorGroupChoices(campusId: number, currentGroupId: number | null) {
      const res = await ApiClient.fetchCareGroups(campusId);
      const choices: GroupChoice[] = [{ groupId: null, label: "暂不指定晚托组" }];
      res.care_groups.forEach((g) => {
        choices.push({ groupId: g.id, label: g.name });
      });
      const idx = Math.max(
        0,
        choices.findIndex((c) => c.groupId === currentGroupId)
      );
      this.setData({
        tutorGroupChoices: choices,
        tutorGroupPickerLabels: choices.map((c) => c.label),
        "tutorForm.careGroupIndex": idx
      });
    },

    async onOpenCreateTutor() {
      const campusIndex = Math.max(
        0,
        this.data.campuses.findIndex((c) => c.id === this.data.selectedCampusId)
      );
      this.setData({
        drawerType: "tutor",
        drawerTitle: "新增辅导老师白名单",
        editingId: 0,
        drawerError: "",
        tutorForm: {
          tutor_name: "",
          phone_number: "",
          campusIndex,
          careGroupIndex: 0
        }
      });
      if (this.data.selectedCampusId) {
        await this.refreshTutorGroupChoices(this.data.selectedCampusId, null);
      }
    },

    async onOpenEditTutor(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.tutorAssignments.find((t) => t.id === id);
      if (!item) {
        return;
      }
      const campusIndex = Math.max(
        0,
        this.data.campuses.findIndex((c) => c.id === item.campus_id)
      );
      this.setData({
        drawerType: "tutor",
        drawerTitle: "修改辅导老师分配",
        editingId: item.id,
        drawerError: "",
        tutorForm: {
          tutor_name: item.tutor_name,
          phone_number: item.phone_number,
          campusIndex,
          careGroupIndex: 0
        }
      });
      await this.refreshTutorGroupChoices(item.campus_id, item.care_group_id);
    },

    async onToggleTutorActive(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const item = this.data.tutorAssignments.find((t) => t.id === id);
      if (!item) {
        return;
      }
      this.setData({ panelError: "" });
      try {
        await ApiClient.updateTutorAssignment(item.id, { active: !item.active });
        wx.showToast({
          title: item.active ? "已停用该老师授权" : "已启用该老师授权",
          icon: "none"
        });
        await this.loadCampusDetails(this.data.selectedCampusId);
        this.triggerEvent("sessionchanged");
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "状态更新失败，请稍后重试";
        this.setData({ panelError: message });
      }
    },

    async onSubmitDrawer() {
      if (this.data.submitting) {
        return;
      }
      this.setData({ submitting: true, drawerError: "", fieldErrors: {} });

      try {
        const { drawerType, editingId, selectedCampusId } = this.data;

        if (drawerType === "campus") {
          const form = this.data.campusForm;
          if (!form.name.trim()) {
            this.setData({ fieldErrors: { campus_name: "请填写校区名称" } });
            return;
          }
          const payload = {
            name: form.name.trim(),
            address: form.address.trim(),
            contact_phone: form.contact_phone.trim(),
            status: CAMPUS_STATUS_VALUES[form.statusIndex] || "open"
          };
          const res = editingId
            ? await ApiClient.updateCampus(editingId, payload)
            : await ApiClient.createCampus(payload);
          this.onCloseDrawer();
          await this.loadAllOrganizationData(res.campus.id);
        } else if (drawerType === "school_class") {
          const form = this.data.schoolClassForm;
          const classNumber = Number(form.class_number);
          const errors: Record<string, string> = {};
          if (!form.school_name.trim()) {
            errors.school_name = "请填写小学名称";
          }
          if (!Number.isInteger(classNumber) || classNumber <= 0) {
            errors.class_number = "请填写大于 0 的整数班号";
          }
          if (Object.keys(errors).length > 0) {
            this.setData({ fieldErrors: errors });
            return;
          }
          const payload = {
            school_name: form.school_name.trim(),
            grade: GRADE_VALUES[form.gradeIndex] || 1,
            class_number: classNumber
          };
          if (editingId) {
            await ApiClient.updateSchoolClass(editingId, payload);
          } else {
            await ApiClient.createSchoolClass(selectedCampusId, payload);
          }
          this.onCloseDrawer();
          await this.loadCampusDetails(selectedCampusId);
        } else if (drawerType === "care_group") {
          const form = this.data.careGroupForm;
          if (!form.name.trim()) {
            this.setData({ fieldErrors: { care_group_name: "请填写晚托组名称" } });
            return;
          }
          const leadChoice = this.data.leadTutorChoices[form.leadTutorIndex];
          const payload = {
            name: form.name.trim(),
            grade_band_description: form.grade_band_description.trim(),
            lead_tutor_user_id: leadChoice ? leadChoice.userId : null
          };
          if (editingId) {
            await ApiClient.updateCareGroup(editingId, payload);
          } else {
            await ApiClient.createCareGroup(selectedCampusId, payload);
          }
          this.onCloseDrawer();
          await this.loadCampusDetails(selectedCampusId);
        } else if (drawerType === "tutor") {
          const form = this.data.tutorForm;
          const campus = this.data.campuses[form.campusIndex];
          const groupChoice = this.data.tutorGroupChoices[form.careGroupIndex];
          const errors: Record<string, string> = {};
          if (!form.tutor_name.trim()) {
            errors.tutor_name = "请填写辅导老师姓名";
          }
          if (!/^1\d{10}$/.test(form.phone_number.trim())) {
            errors.phone_number = "请填写有效 11 位大陆手机号";
          }
          if (Object.keys(errors).length > 0) {
            this.setData({ fieldErrors: errors });
            return;
          }
          if (!campus) {
            this.setData({ drawerError: "请先选择所属校区" });
            return;
          }
          const payload = {
            tutor_name: form.tutor_name.trim(),
            phone_number: form.phone_number.trim(),
            campus_id: campus.id,
            care_group_id: groupChoice ? groupChoice.groupId : null
          };
          if (editingId) {
            await ApiClient.updateTutorAssignment(editingId, payload);
          } else {
            await ApiClient.createTutorAssignment(payload);
          }
          this.onCloseDrawer();
          await this.loadAllOrganizationData(campus.id);
          this.triggerEvent("sessionchanged");
        }

        wx.showToast({ title: "已保存", icon: "none" });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "保存失败，请检查输入后重试";
        this.setData({ drawerError: message });
      } finally {
        this.setData({ submitting: false });
      }
    }
  }
});
