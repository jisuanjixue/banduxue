// Thin WeChat Mini Program component shell for the Manager Student Lifecycle & Renewal panel.
// All Campus-cascading filters, cross-campus form option guards, single-flight renew/archive/invite
// locks, and sub-drawer coordination live in modules/manager-students-flow.ts.

import { mountWechatManagerStudentsFlow } from "../../adapters/manager-students-wechat";
import {
  DecoratedManagerStudentItem,
  EMPTY_MANAGER_STUDENTS_SUMMARY,
  MANAGER_STUDENT_GRADE_LABELS,
  MANAGER_STUDENT_STATUS_TABS,
  ManagerStudentFormState,
  ManagerStudentMoreAction,
  ManagerStudentsFlow,
  ManagerStudentStatusFilterKey
} from "../../modules/manager-students-flow";
import { CampusItem, CareGroupItem, SchoolClassItem } from "../../types/organization";
import {
  ManagerStudentsSummary,
  StudentItem,
  StudentLifecycleStatus
} from "../../types/student";
import { addDaysIsoDate } from "../../utils/date";

const MORE_ACTIONS: ReadonlySet<string> = new Set<ManagerStudentMoreAction>([
  "invite",
  "redeem",
  "growth",
  "profile",
  "edit",
  "archive"
]);

function parseMoreAction(raw: unknown): ManagerStudentMoreAction | null {
  const value = String(raw || "");
  return MORE_ACTIONS.has(value) ? (value as ManagerStudentMoreAction) : null;
}

Component({
  properties: {
    refreshNonce: {
      type: Number,
      value: 0
    }
  },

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

    statusTabs: MANAGER_STUDENT_STATUS_TABS,
    statusFilter: "all" as ManagerStudentStatusFilterKey,

    students: [] as DecoratedManagerStudentItem[],
    expiringSoonStudents: [] as StudentItem[],
    moreSheetVisible: false,
    activeMoreStudent: null as DecoratedManagerStudentItem | null,
    redeemModalVisible: false,
    redeemStudentId: 0,
    redeemStudentName: "",
    growthDrawerVisible: false,
    growthStudentId: 0,
    growthStudentName: "",
    profileDrawerVisible: false,
    profileStudentId: 0,
    profileStudentName: "",
    summary: { ...EMPTY_MANAGER_STUDENTS_SUMMARY } as ManagerStudentsSummary,

    drawerOpen: false,
    editingId: 0,
    editingLifecycleStatus: "in_care" as StudentLifecycleStatus,
    drawerError: "",
    fieldErrors: {} as Record<string, string>,
    gradeLabels: MANAGER_STUDENT_GRADE_LABELS,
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
      care_expires_on: addDaysIsoDate(30)
    } as ManagerStudentFormState
  },

  lifetimes: {
    attached() {
      const host = this as unknown as { _flow?: ManagerStudentsFlow };
      host._flow = mountWechatManagerStudentsFlow(this);
      void host._flow.bootstrap();
    },
    detached() {
      const host = this as unknown as { _flow?: ManagerStudentsFlow };
      host._flow?.dispose();
      host._flow = undefined;
    }
  },

  observers: {
    refreshNonce(val: number) {
      void this.flow()?.handleRefreshNonce(val);
    }
  },

  methods: {
    flow(): ManagerStudentsFlow | undefined {
      return (this as unknown as { _flow?: ManagerStudentsFlow })._flow;
    },

    onFilterCampusChange(event: WechatMiniprogram.PickerChange) {
      void this.flow()?.selectFilterCampus(Number(event.detail.value || 0));
    },

    onFilterGroupChange(event: WechatMiniprogram.PickerChange) {
      void this.flow()?.selectFilterGroup(Number(event.detail.value || 0));
    },

    onFilterClassChange(event: WechatMiniprogram.PickerChange) {
      void this.flow()?.selectFilterClass(Number(event.detail.value || 0));
    },

    onSelectStatusFilter(event: WechatMiniprogram.TouchEvent) {
      const key = String(event.currentTarget.dataset.key || "all") as ManagerStudentStatusFilterKey;
      void this.flow()?.selectStatusFilter(key);
    },

    onOpenCreateStudent() {
      void this.flow()?.openCreateStudent();
    },

    onOpenEditStudent(event: WechatMiniprogram.TouchEvent) {
      void this.flow()?.openEditStudent(Number(event.currentTarget.dataset.id || 0));
    },

    onCloseDrawer() {
      this.flow()?.closeDrawer();
    },

    onFormInput(event: WechatMiniprogram.Input) {
      const field = String(event.currentTarget.dataset.field || "");
      if (field === "full_name" || field === "nickname") {
        this.flow()?.setFormTextField(field, event.detail.value);
      }
    },

    onFormCampusChange(event: WechatMiniprogram.PickerChange) {
      void this.flow()?.selectFormCampus(Number(event.detail.value || 0));
    },

    onFormGradeChange(event: WechatMiniprogram.PickerChange) {
      this.flow()?.selectFormGrade(Number(event.detail.value || 0));
    },

    onFormClassChange(event: WechatMiniprogram.PickerChange) {
      this.flow()?.selectFormClass(Number(event.detail.value || 0));
    },

    onFormGroupChange(event: WechatMiniprogram.PickerChange) {
      this.flow()?.selectFormGroup(Number(event.detail.value || 0));
    },

    onFormDateChange(event: WechatMiniprogram.PickerChange) {
      this.flow()?.setFormExpiresOn(String(event.detail.value || ""));
    },

    onSubmitStudent() {
      void this.flow()?.submitStudent();
    },

    onQuickRenew(event: WechatMiniprogram.TouchEvent) {
      void this.flow()?.quickRenew(Number(event.currentTarget.dataset.id || 0));
    },

    onInvitePrimaryParent(event: WechatMiniprogram.TouchEvent) {
      void this.flow()?.invitePrimaryParent(Number(event.currentTarget.dataset.id || 0));
    },

    onArchiveStudent(event: WechatMiniprogram.TouchEvent) {
      void this.flow()?.archiveStudent(Number(event.currentTarget.dataset.id || 0));
    },

    onOpenMoreSheet(event: WechatMiniprogram.TouchEvent) {
      this.flow()?.openMoreSheet(Number(event.currentTarget.dataset.id || 0));
    },

    onCloseMoreSheet() {
      this.flow()?.closeMoreSheet();
    },

    onTapMoreAction(event: WechatMiniprogram.TouchEvent) {
      const action = parseMoreAction(event.currentTarget.dataset.action);
      if (action) {
        void this.flow()?.handleMoreAction(action);
      }
    },

    onOpenRedeemModal(event: WechatMiniprogram.TouchEvent) {
      this.flow()?.openRedeemModal(
        Number(event.currentTarget.dataset.id || 0),
        String(event.currentTarget.dataset.name || "")
      );
    },

    onCloseRedeemModal() {
      this.flow()?.closeRedeemModal();
    },

    onRedeemedPoints() {
      void this.flow()?.reloadStudents();
    },

    onOpenGrowthDrawer(event: WechatMiniprogram.TouchEvent) {
      this.flow()?.openGrowthDrawer(
        Number(event.currentTarget.dataset.id || 0),
        String(event.currentTarget.dataset.name || "")
      );
    },

    onCloseGrowthDrawer() {
      this.flow()?.closeGrowthDrawer();
    },

    onGrowthDrawerUpdated() {
      void this.flow()?.reloadStudents();
    },

    onOpenProfileDrawer(event: WechatMiniprogram.TouchEvent) {
      this.flow()?.openProfileDrawer(
        Number(event.currentTarget.dataset.id || 0),
        String(event.currentTarget.dataset.name || "")
      );
    },

    onCloseProfileDrawer() {
      this.flow()?.closeProfileDrawer();
    },

    onProfileDrawerUpdated() {
      void this.flow()?.reloadStudents();
    }
  }
});
