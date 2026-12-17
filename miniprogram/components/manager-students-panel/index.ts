import { ApiClient, ApiRequestError } from "../../services/api";
import { CampusItem, CareGroupItem, SchoolClassItem } from "../../types/organization";
import { buildInvitationSharePayload } from "../../types/share";
import {
  ManagerStudentsSummary,
  StudentFilterParams,
  StudentItem,
  StudentLifecycleStatus
} from "../../types/student";
import { addDaysIsoDate } from "../../utils/date";

type StatusFilterKey = "all" | "in_care" | "expiring_soon" | "expired" | "archived";

interface DecoratedStudentItem extends StudentItem {
  avatar_char: string;
}

const GRADE_VALUES = [1, 2, 3, 4, 5, 6];
const GRADE_LABELS = ["1 年级", "2 年级", "3 年级", "4 年级", "5 年级", "6 年级"];
const STATUS_TABS: Array<{ key: StatusFilterKey; label: string }> = [
  { key: "all", label: "全部" },
  { key: "in_care", label: "在托" },
  { key: "expiring_soon", label: "即将到期" },
  { key: "expired", label: "已到期" },
  { key: "archived", label: "已归档" }
];

function formatDateOffset(daysFromToday: number): string {
  return addDaysIsoDate(daysFromToday);
}

Component({
  data: {
    loading: false,
    submitting: false,
    panelError: "",

    campuses: [] as CampusItem[],
    filterGroups: [] as CareGroupItem[],
    filterClasses: [] as SchoolClassItem[],
    campusFilterLabels: ["全部校区"] as string[],
    groupFilterLabels: ["全部晚托组"] as string[],
    classFilterLabels: ["全部日校班级"] as string[],
    filterCampusIndex: 0,
    filterGroupIndex: 0,
    filterClassIndex: 0,

    statusTabs: STATUS_TABS,
    statusFilter: "all" as StatusFilterKey,

    students: [] as DecoratedStudentItem[],
    expiringSoonStudents: [] as StudentItem[],
    moreSheetVisible: false,
    activeMoreStudent: null as DecoratedStudentItem | null,
    redeemModalVisible: false,
    redeemStudentId: 0,
    redeemStudentName: "",
    growthDrawerVisible: false,
    growthStudentId: 0,
    growthStudentName: "",
    profileDrawerVisible: false,
    profileStudentId: 0,
    profileStudentName: "",
    summary: {
      total_count: 0,
      in_care_count: 0,
      expired_count: 0,
      archived_count: 0,
      expiring_soon_count: 0
    } as ManagerStudentsSummary,

    drawerOpen: false,
    editingId: 0,
    editingLifecycleStatus: "in_care",
    drawerError: "",
    fieldErrors: {} as Record<string, string>,
    gradeLabels: GRADE_LABELS,
    formCampusLabels: [] as string[],
    formClasses: [] as SchoolClassItem[],
    formClassLabels: [] as string[],
    formGroups: [] as CareGroupItem[],
    formGroupLabels: [] as string[],
    studentForm: {
      full_name: "",
      nickname: "",
      campusIndex: 0,
      gradeIndex: 0,
      classIndex: 0,
      groupIndex: 0,
      care_expires_on: formatDateOffset(30)
    }
  },

  lifetimes: {
    attached() {
      this.bootstrap();
    }
  },

  methods: {
    async bootstrap() {
      this.setData({ loading: true, panelError: "" });
      try {
        const { campuses } = await ApiClient.fetchCampuses();
        const campusFilterLabels = ["全部校区", ...campuses.map((c) => c.name)];
        this.setData({
          campuses,
          campusFilterLabels,
          formCampusLabels: campuses.map((c) => c.name)
        });

        if (campuses.length > 0) {
          this.setData({ filterCampusIndex: 1 });
          await this.loadFilterOptionsForCampus(campuses[0].id);
        }
        await this.loadStudents();
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "加载学员数据失败，请稍后重试";
        this.setData({ panelError: message });
      } finally {
        this.setData({ loading: false });
      }
    },

    async fetchCampusOptions(campusId: number): Promise<{
      careGroups: CareGroupItem[];
      schoolClasses: SchoolClassItem[];
    }> {
      const [groupsRes, classesRes] = await Promise.all([
        ApiClient.fetchCareGroups(campusId),
        ApiClient.fetchSchoolClasses(campusId)
      ]);
      return {
        careGroups: groupsRes.care_groups,
        schoolClasses: classesRes.school_classes
      };
    },

    async loadFilterOptionsForCampus(campusId: number | null) {
      if (!campusId) {
        this.setData({
          filterGroups: [],
          filterClasses: [],
          groupFilterLabels: ["全部晚托组"],
          classFilterLabels: ["全部日校班级"],
          filterGroupIndex: 0,
          filterClassIndex: 0
        });
        return;
      }

      const { careGroups, schoolClasses } = await this.fetchCampusOptions(campusId);
      this.setData({
        filterGroups: careGroups,
        filterClasses: schoolClasses,
        groupFilterLabels: ["全部晚托组", ...careGroups.map((g) => g.name)],
        classFilterLabels: ["全部日校班级", ...schoolClasses.map((sc) => sc.full_name)],
        filterGroupIndex: 0,
        filterClassIndex: 0
      });
    },

    buildActiveFilters(): StudentFilterParams {
      const filters: StudentFilterParams = {};
      if (this.data.filterCampusIndex > 0) {
        const campus = this.data.campuses[this.data.filterCampusIndex - 1];
        if (campus) {
          filters.campus_id = campus.id;
        }
      }
      if (this.data.filterGroupIndex > 0) {
        const group = this.data.filterGroups[this.data.filterGroupIndex - 1];
        if (group) {
          filters.care_group_id = group.id;
        }
      }
      if (this.data.filterClassIndex > 0) {
        const schoolClass = this.data.filterClasses[this.data.filterClassIndex - 1];
        if (schoolClass) {
          filters.school_class_id = schoolClass.id;
        }
      }

      if (this.data.statusFilter === "expiring_soon") {
        filters.expiring_soon = true;
      } else if (this.data.statusFilter !== "all") {
        filters.lifecycle_status = this.data.statusFilter as StudentLifecycleStatus;
      }
      return filters;
    },

    async loadStudents() {
      this.setData({ panelError: "" });
      const res = await ApiClient.fetchManagerStudents(this.buildActiveFilters());
      const decorated: DecoratedStudentItem[] = (res.students || []).map((s) => ({
        ...s,
        avatar_char: (s.full_name || s.nickname || "学").slice(0, 1)
      }));
      this.setData({
        students: decorated,
        expiringSoonStudents: res.expiring_soon_students,
        summary: res.summary,
        moreSheetVisible: false,
        activeMoreStudent: null
      });
    },

    async onFilterCampusChange(event: WechatMiniprogram.PickerChange) {
      const idx = Number(event.detail.value || 0);
      this.setData({ filterCampusIndex: idx });
      const campus = idx > 0 ? this.data.campuses[idx - 1] : null;
      await this.loadFilterOptionsForCampus(campus ? campus.id : null);
      await this.loadStudents();
    },

    async onFilterGroupChange(event: WechatMiniprogram.PickerChange) {
      this.setData({ filterGroupIndex: Number(event.detail.value || 0) });
      await this.loadStudents();
    },

    async onFilterClassChange(event: WechatMiniprogram.PickerChange) {
      this.setData({ filterClassIndex: Number(event.detail.value || 0) });
      await this.loadStudents();
    },

    async onSelectStatusFilter(event: WechatMiniprogram.TouchEvent) {
      const key = String(event.currentTarget.dataset.key || "all") as StatusFilterKey;
      if (key === this.data.statusFilter) {
        return;
      }
      this.setData({ statusFilter: key });
      await this.loadStudents();
    },

    async loadFormOptionsForCampus(
      campusId: number,
      selectedClassId: number | null,
      selectedGroupId: number | null
    ) {
      const { careGroups, schoolClasses } = await this.fetchCampusOptions(campusId);
      const classIdx = selectedClassId
        ? Math.max(0, schoolClasses.findIndex((c) => c.id === selectedClassId))
        : 0;
      const groupIdx = selectedGroupId
        ? Math.max(0, careGroups.findIndex((g) => g.id === selectedGroupId))
        : 0;

      this.setData({
        formClasses: schoolClasses,
        formClassLabels: schoolClasses.map((c) => c.full_name),
        formGroups: careGroups,
        formGroupLabels: careGroups.map((g) => g.name),
        "studentForm.classIndex": classIdx,
        "studentForm.groupIndex": groupIdx
      });
    },

    async onOpenCreateStudent() {
      const defaultCampusIndex =
        this.data.filterCampusIndex > 0 ? this.data.filterCampusIndex - 1 : 0;
      const campus = this.data.campuses[defaultCampusIndex];
      if (!campus) {
        return;
      }

      this.setData({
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
          care_expires_on: formatDateOffset(30)
        }
      });
      await this.loadFormOptionsForCampus(campus.id, null, null);
    },

    async onOpenEditStudent(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      await this.openEditStudentById(id);
    },

    async openEditStudentById(id: number) {
      const student = this.data.students.find((s) => s.id === id);
      if (!student) {
        return;
      }

      const campusIndex = Math.max(
        0,
        this.data.campuses.findIndex((c) => c.id === student.campus_id)
      );
      this.setData({
        drawerOpen: true,
        editingId: student.id,
        editingLifecycleStatus: student.lifecycle_status,
        drawerError: "",
        fieldErrors: {},
        studentForm: {
          full_name: student.full_name,
          nickname: student.nickname,
          campusIndex,
          gradeIndex: Math.max(0, GRADE_VALUES.indexOf(student.grade)),
          classIndex: 0,
          groupIndex: 0,
          care_expires_on: student.care_expires_on
        }
      });
      await this.loadFormOptionsForCampus(
        student.campus_id,
        student.school_class_id,
        student.care_group_id
      );
    },

    onCloseDrawer() {
      this.setData({ drawerOpen: false, editingId: 0, drawerError: "", fieldErrors: {} });
    },

    onFormInput(event: WechatMiniprogram.Input) {
      const field = String(event.currentTarget.dataset.field || "");
      if (!field) {
        return;
      }
      this.setData({
        [`studentForm.${field}`]: event.detail.value,
        drawerError: "",
        fieldErrors: {}
      });
    },

    async onFormCampusChange(event: WechatMiniprogram.PickerChange) {
      const idx = Number(event.detail.value || 0);
      this.setData({ "studentForm.campusIndex": idx, fieldErrors: {} });
      const campus = this.data.campuses[idx];
      if (campus) {
        await this.loadFormOptionsForCampus(campus.id, null, null);
      }
    },

    onFormGradeChange(event: WechatMiniprogram.PickerChange) {
      this.setData({ "studentForm.gradeIndex": Number(event.detail.value || 0) });
    },

    onFormClassChange(event: WechatMiniprogram.PickerChange) {
      this.setData({ "studentForm.classIndex": Number(event.detail.value || 0), fieldErrors: {} });
    },

    onFormGroupChange(event: WechatMiniprogram.PickerChange) {
      this.setData({ "studentForm.groupIndex": Number(event.detail.value || 0), fieldErrors: {} });
    },

    onFormDateChange(event: WechatMiniprogram.PickerChange) {
      this.setData({
        "studentForm.care_expires_on": String(event.detail.value || ""),
        fieldErrors: {}
      });
    },

    async onSubmitStudent() {
      if (this.data.submitting) {
        return;
      }

      const form = this.data.studentForm;
      const campus = this.data.campuses[form.campusIndex];
      const schoolClass = this.data.formClasses[form.classIndex];
      const careGroup = this.data.formGroups[form.groupIndex];
      const errors: Record<string, string> = {};

      if (!form.full_name.trim()) {
        errors.full_name = "请填写学员真实姓名";
      }
      if (!form.nickname.trim()) {
        errors.nickname = "请填写学员小名或昵称";
      }
      if (!schoolClass) {
        errors.school_class_id = "请先为该校区创建日校班级";
      }
      if (!careGroup) {
        errors.care_group_id = "请先为该校区创建晚托组";
      }
      if (!form.care_expires_on) {
        errors.care_expires_on = "请选择托管到期日";
      }
      if (Object.keys(errors).length > 0 || !campus || !schoolClass || !careGroup) {
        this.setData({ fieldErrors: errors });
        return;
      }

      this.setData({ submitting: true, drawerError: "", fieldErrors: {} });
      try {
        const payload = {
          campus_id: campus.id,
          school_class_id: schoolClass.id,
          care_group_id: careGroup.id,
          full_name: form.full_name.trim(),
          nickname: form.nickname.trim(),
          grade: GRADE_VALUES[form.gradeIndex] || 1,
          care_expires_on: form.care_expires_on
        };

        if (this.data.editingId) {
          await ApiClient.updateStudent(this.data.editingId, payload);
        } else {
          await ApiClient.createStudent(payload);
        }

        this.onCloseDrawer();
        await this.loadStudents();
        wx.showToast({ title: "学员档案已保存", icon: "none" });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "保存学员档案失败，请检查输入";
        this.setData({ drawerError: message });
      } finally {
        this.setData({ submitting: false });
      }
    },

    async onQuickRenew(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      if (!id) {
        return;
      }

      this.setData({ panelError: "" });
      try {
        await ApiClient.renewStudent(id, { extend_days: 30 });
        await this.loadStudents();
        wx.showToast({ title: "已续期 30 天并保持在托", icon: "none" });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "续期操作失败，请稍后重试";
        this.setData({ panelError: message });
      }
    },

    async onInvitePrimaryParent(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      await this.invitePrimaryParentById(id);
    },

    async invitePrimaryParentById(id: number) {
      if (!id) {
        return;
      }
      this.setData({ panelError: "" });
      try {
        const { invitation } = await ApiClient.issuePrimaryParentInvitation(id);
        this.triggerEvent("openshare", { payload: buildInvitationSharePayload(invitation) });
      } catch (error) {
        const message =
          error instanceof ApiRequestError ? error.message : "生成邀请卡片失败，请稍后重试";
        this.setData({ panelError: message });
      }
    },

    onArchiveStudent(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      this.archiveStudentById(id);
    },

    archiveStudentById(id: number) {
      const student = this.data.students.find((s) => s.id === id);
      if (!student) {
        return;
      }

      wx.showModal({
        title: "确认归档学员",
        content: `确认将 ${student.full_name}（${student.nickname}）设为“已归档”吗？归档后不再出现在每日点名与到期提醒中。`,
        confirmText: "确认归档",
        confirmColor: "#C83E37",
        success: async (res) => {
          if (!res.confirm) {
            return;
          }
          try {
            await ApiClient.archiveStudent(id);
            await this.loadStudents();
            wx.showToast({ title: "学员已归档", icon: "none" });
          } catch (error) {
            const message =
              error instanceof ApiRequestError ? error.message : "归档失败，请稍后重试";
            this.setData({ panelError: message });
          }
        }
      });
    },

    onOpenMoreSheet(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const student = this.data.students.find((s) => s.id === id) || null;
      if (!student) {
        return;
      }
      this.setData({
        activeMoreStudent: student,
        moreSheetVisible: true
      });
    },

    onCloseMoreSheet() {
      this.setData({ moreSheetVisible: false });
    },

    onTapMoreAction(event: WechatMiniprogram.TouchEvent) {
      const action = String(event.currentTarget.dataset.action || "");
      const student = this.data.activeMoreStudent;
      if (!student) {
        return;
      }
      this.setData({ moreSheetVisible: false });

      if (action === "invite") {
        this.invitePrimaryParentById(student.id);
        return;
      }
      if (action === "redeem") {
        this.setData({
          redeemStudentId: student.id,
          redeemStudentName: student.nickname,
          redeemModalVisible: true
        });
        return;
      }
      if (action === "growth") {
        this.setData({
          growthStudentId: student.id,
          growthStudentName: student.nickname,
          growthDrawerVisible: true
        });
        return;
      }
      if (action === "profile") {
        this.setData({
          profileStudentId: student.id,
          profileStudentName: student.nickname,
          profileDrawerVisible: true
        });
        return;
      }
      if (action === "edit") {
        this.openEditStudentById(student.id);
        return;
      }
      if (action === "archive") {
        this.archiveStudentById(student.id);
      }
    },

    onOpenRedeemModal(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const name = String(event.currentTarget.dataset.name || "");
      if (!id) {
        return;
      }
      this.setData({
        redeemStudentId: id,
        redeemStudentName: name,
        redeemModalVisible: true
      });
    },

    onCloseRedeemModal() {
      this.setData({ redeemModalVisible: false });
    },

    onRedeemedPoints() {
      this.loadStudents();
    },

    onOpenGrowthDrawer(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const name = String(event.currentTarget.dataset.name || "");
      if (!id) {
        return;
      }
      this.setData({
        growthStudentId: id,
        growthStudentName: name,
        growthDrawerVisible: true
      });
    },

    onCloseGrowthDrawer() {
      this.setData({ growthDrawerVisible: false });
    },

    onGrowthDrawerUpdated() {
      this.loadStudents();
    },

    onOpenProfileDrawer(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      const name = String(event.currentTarget.dataset.name || "");
      if (!id) {
        return;
      }
      this.setData({
        profileStudentId: id,
        profileStudentName: name,
        profileDrawerVisible: true
      });
    },

    onCloseProfileDrawer() {
      this.setData({ profileDrawerVisible: false });
    },

    onProfileDrawerUpdated() {
      this.loadStudents();
    }
  }
});
