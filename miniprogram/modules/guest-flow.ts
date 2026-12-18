import {
  ClaimTrialPassInput,
  GuestDiagnosisItem,
  GuestDiagnosisSubmitPayload,
  GuestLandingPayload,
  GuestReferrerBanner,
  GuestTrialPassClaimPayload,
  GuestTrialPassItem,
  OpenCampusOption,
  ReferralAttributionInput
} from "../types/acquisition";
import { SessionPayload } from "../types/session";
import { buildCode39SvgDataUri } from "../utils/barcode";
import { formatApiError, ScopedAsyncController } from "../utils/request-guard";

const GRADE_OPTIONS = [1, 2, 3, 4, 5, 6];

export type GuestFlowPhase = "idle" | "authorizing" | "uploading" | "claiming";

export interface GuestTrialPassViewItem extends GuestTrialPassItem {
  barcode_uri: string;
}

export interface TrialPassCardView {
  authenticated: boolean;
  authorizing: boolean;
  claimingPass: boolean;
  highlighted: boolean;
  referrer: GuestReferrerBanner | null;
  gradeOptions: number[];
  campusNames: string[];
  selectedCampusIndex: number;
  viewPasses: GuestTrialPassViewItem[];
  showClaimFormWhenHasPass: boolean;
  passChildNickname: string;
  passSchoolName: string;
  passGrade: number;
  plannedVisitDate: string;
  minVisitDate: string;
  maxVisitDate: string;
  passNoticeMessage: string;
  passErrorMessage: string;
}

export interface GuestViewState {
  phase: GuestFlowPhase;
  loading: boolean;
  busy: boolean;
  authorizing: boolean;
  authenticated: boolean;
  phoneMasked: string;
  quotaLimit: number;
  usedCount: number;
  remainingQuota: number;
  quotaExhausted: boolean;
  referrer: GuestReferrerBanner | null;
  diagnoses: GuestDiagnosisItem[];
  gradeOptions: number[];
  selectedGrade: number;
  noticeMessage: string;
  errorMessage: string;
  pass: TrialPassCardView;
}

export interface GuestRouteInput {
  refreshNonce: number;
  referralCode: string;
  referralScene: string;
}

export type TrialPassIntent =
  | { type: "passField"; field: "childNickname" | "schoolName" | "plannedVisitDate"; value: string }
  | { type: "passGrade"; grade: number }
  | { type: "passCampus"; index: number }
  | { type: "passToggleExtraForm" }
  | { type: "passCopyCode"; code: string }
  | { type: "passPhoneAuth"; phoneCode?: string }
  | { type: "passClaim" };

export type GuestAction =
  | TrialPassIntent
  | { type: "diagnosisPhoneAuth"; phoneCode?: string }
  | { type: "diagnosisGrade"; grade: number }
  | { type: "diagnosisUpload" }
  | { type: "diagnosisPreviewPhoto"; url: string }
  | { type: "focusTrialPass" };

// Port for owned Rails 8 backend + session storage (Production adapter wraps ApiClient/SessionService;
// Node tests inject deterministic in-memory fakes).
export interface GuestBackendPort {
  fetchLanding(referral?: ReferralAttributionInput): Promise<GuestLandingPayload>;
  loginWithPhone(
    phoneCode: string,
    referral: ReferralAttributionInput | null
  ): Promise<SessionPayload>;
  uploadDiagnosis(params: {
    filePath: string;
    child_grade: number;
    referral: ReferralAttributionInput | null;
  }): Promise<GuestDiagnosisSubmitPayload>;
  fetchDiagnosis(diagnosisId: number): Promise<GuestDiagnosisSubmitPayload>;
  claimTrialPass(input: ClaimTrialPassInput): Promise<GuestTrialPassClaimPayload>;
  getPendingReferral(): ReferralAttributionInput | null;
  clearPendingReferral(): void;
}

// Port for external WeChat runtime side effects (mocked in headless Node tests).
export interface GuestDevicePort {
  chooseImage(): Promise<string | null>;
  copyText(text: string): Promise<void>;
  toast(title: string): void;
  scrollTo(selector: string): void;
  previewImage(url: string): void;
}

export interface GuestFlowCallbacks {
  onStateChange(state: GuestViewState, patch: Partial<GuestViewState>): void;
  onSessionChanged(): void;
}

export interface GuestFlowOptions {
  pollIntervalMs?: number;
  pollMaxAttempts?: number;
  now?: () => Date;
}

// Deep headless Guest experience module with a minimal 4-method interface.
export interface GuestFlow {
  getState(): GuestViewState;
  syncRoute(route: GuestRouteInput): Promise<void>;
  dispatch(action: GuestAction): Promise<void>;
  dispose(): void;
}

function decorateTrialPasses(passes: GuestTrialPassItem[]): GuestTrialPassViewItem[] {
  return passes.map((p) => ({
    ...p,
    barcode_uri: buildCode39SvgDataUri(p.code)
  }));
}

function formatLocalIsoDate(baseDate: Date, offsetDays = 0): string {
  const date = new Date(baseDate.getTime());
  date.setDate(date.getDate() + offsetDays);
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

function isQuotaExhaustedError(error: unknown): error is { code: string; message: string } {
  return (
    typeof error === "object" &&
    error !== null &&
    (error as { code?: unknown }).code === "guest_diagnosis_quota_exhausted" &&
    typeof (error as { message?: unknown }).message === "string"
  );
}

export function createGuestFlow(
  ports: { backend: GuestBackendPort; device: GuestDevicePort },
  callbacks: GuestFlowCallbacks,
  options: GuestFlowOptions = {}
): GuestFlow {
  const now = options.now ?? (() => new Date());
  const baseDate = now();

  const landingController = new ScopedAsyncController();
  const mutationController = new ScopedAsyncController();

  let disposed = false;
  let route: GuestRouteInput = { refreshNonce: 0, referralCode: "", referralScene: "" };
  let campuses: OpenCampusOption[] = [];
  let selectedCampusId = 0;
  let rawTrialPasses: GuestTrialPassItem[] = [];
  let pendingRefresh = false;

  let state: GuestViewState = {
    phase: "idle",
    loading: false,
    busy: false,
    authorizing: false,
    authenticated: false,
    phoneMasked: "",
    quotaLimit: 2,
    usedCount: 0,
    remainingQuota: 2,
    quotaExhausted: false,
    referrer: null,
    diagnoses: [],
    gradeOptions: GRADE_OPTIONS,
    selectedGrade: 3,
    noticeMessage: "",
    errorMessage: "",
    pass: {
      authenticated: false,
      authorizing: false,
      claimingPass: false,
      highlighted: false,
      referrer: null,
      gradeOptions: GRADE_OPTIONS,
      campusNames: [],
      selectedCampusIndex: 0,
      viewPasses: [],
      showClaimFormWhenHasPass: false,
      passChildNickname: "",
      passSchoolName: "",
      passGrade: 3,
      plannedVisitDate: formatLocalIsoDate(baseDate, 1),
      minVisitDate: formatLocalIsoDate(baseDate, 0),
      maxVisitDate: formatLocalIsoDate(baseDate, 60),
      passNoticeMessage: "",
      passErrorMessage: ""
    }
  };

  function contextKey(): string {
    return `guest:${route.referralCode || ""}:${route.referralScene || ""}`;
  }

  function buildReferralInput(): ReferralAttributionInput | null {
    const pending = ports.backend.getPendingReferral();
    // Always prioritize the FIRST captured pending referral over later launch params.
    const referralCode = pending?.referral_code || route.referralCode || "";
    const scene = pending?.scene || route.referralScene || "";
    if (!referralCode && !scene && !pending?.referrer_parent_id) {
      return null;
    }
    return {
      referral_code: referralCode || undefined,
      scene: scene || undefined,
      referrer_parent_id: pending?.referrer_parent_id,
      referrer_student_id: pending?.referrer_student_id
    };
  }

  function emit(patch: Partial<GuestViewState>, passPatch?: Partial<TrialPassCardView>): void {
    if (disposed) {
      return;
    }
    const mergedPatch: Partial<GuestViewState> = { ...patch };
    const nextPassPatch: Partial<TrialPassCardView> = { ...(passPatch || {}) };

    // Keep pass sub-view in lockstep with shared auth/phase/referrer fields.
    if (mergedPatch.authenticated !== undefined) {
      nextPassPatch.authenticated = mergedPatch.authenticated;
    }
    if (mergedPatch.authorizing !== undefined) {
      nextPassPatch.authorizing = mergedPatch.authorizing;
    }
    if (mergedPatch.referrer !== undefined) {
      nextPassPatch.referrer = mergedPatch.referrer;
    }
    if (mergedPatch.phase !== undefined) {
      nextPassPatch.claimingPass = mergedPatch.phase === "claiming";
    }

    if (Object.keys(nextPassPatch).length > 0) {
      mergedPatch.pass = { ...state.pass, ...nextPassPatch };
    }

    state = { ...state, ...mergedPatch };
    callbacks.onStateChange(state, mergedPatch);
  }

  function reconcileCampuses(nextCampuses: OpenCampusOption[], defaultCampusId: number | null) {
    campuses = nextCampuses;
    const campusNames = nextCampuses.map((c) => c.name);
    const preferredId =
      selectedCampusId && nextCampuses.some((c) => c.id === selectedCampusId)
        ? selectedCampusId
        : defaultCampusId || (nextCampuses[0] ? nextCampuses[0].id : 0);
    const campusIdx = Math.max(
      0,
      nextCampuses.findIndex((c) => c.id === preferredId)
    );
    selectedCampusId = nextCampuses[campusIdx] ? nextCampuses[campusIdx].id : 0;
    return { campusNames, selectedCampusIndex: campusIdx };
  }

  function hasFilledClaimForm(): boolean {
    return (
      state.pass.passChildNickname.trim().length > 0 &&
      state.pass.passSchoolName.trim().length > 0 &&
      selectedCampusId > 0
    );
  }

  function schedulePollDiagnosis(diagnosisId: number): void {
    mutationController.poll({
      getContextKey: () => contextKey(),
      intervalMs: options.pollIntervalMs,
      maxAttempts: options.pollMaxAttempts,
      tick: () => ports.backend.fetchDiagnosis(diagnosisId),
      shouldContinue: ({ diagnosis }) =>
        diagnosis.status === "queued" || diagnosis.status === "processing",
      onTick: ({ lead, diagnosis }) => {
        const updated = state.diagnoses.some((d) => d.id === diagnosis.id)
          ? state.diagnoses.map((d) => (d.id === diagnosis.id ? diagnosis : d))
          : [diagnosis, ...state.diagnoses];
        emit({
          usedCount: lead.diagnosis_used_count,
          quotaLimit: lead.diagnosis_quota_limit,
          remainingQuota: lead.remaining_quota,
          quotaExhausted: lead.quota_exhausted,
          referrer: lead.referrer || state.referrer,
          diagnoses: updated
        });
      },
      onComplete: ({ diagnosis }) => {
        if (diagnosis.status === "succeeded") {
          emit({
            noticeMessage: "AI 错题薄弱点诊断已完成，下滑查看错因分析与家庭陪伴建议。"
          });
        } else if (diagnosis.status === "failed") {
          emit({
            noticeMessage: "",
            errorMessage: diagnosis.error_message || "AI 诊断未能完成，请更换清晰照片重试。"
          });
        }
      },
      onError: (error) => {
        emit({
          errorMessage: formatApiError(error, "获取诊断结果失败，请稍后刷新查看")
        });
      },
      onTimeout: () => {
        emit({
          noticeMessage: "AI 仍在后台精细解析错题照片，请稍后下拉或刷新查看完整诊断结果。"
        });
      }
    });
  }

  async function loadLanding(): Promise<void> {
    if (disposed) {
      return;
    }
    const referral = buildReferralInput();
    await landingController.run({
      getContextKey: () => contextKey(),
      onStart: () => emit({ loading: true, errorMessage: "" }),
      task: () => ports.backend.fetchLanding(referral || undefined),
      onSuccess: (payload) => {
        // Clear rejected unauthenticated pending referrals so a valid later referral can lock.
        if (!payload.authenticated && referral && !payload.referrer) {
          ports.backend.clearPendingReferral();
        }
        const campusPatch = reconcileCampuses(payload.campuses || [], payload.default_campus_id);
        rawTrialPasses = payload.trial_passes || [];

        emit(
          {
            authenticated: payload.authenticated,
            phoneMasked: payload.phone_masked || "",
            quotaLimit: payload.quota_limit,
            usedCount: payload.used_count,
            remainingQuota: payload.remaining_quota,
            quotaExhausted: payload.quota_exhausted,
            referrer: payload.referrer,
            diagnoses: payload.diagnoses || []
          },
          {
            ...campusPatch,
            viewPasses: decorateTrialPasses(rawTrialPasses)
          }
        );

        const pending = (payload.diagnoses || []).find(
          (d) => d.status === "queued" || d.status === "processing"
        );
        if (pending) {
          schedulePollDiagnosis(pending.id);
        }
      },
      onError: (error) => {
        emit({ errorMessage: formatApiError(error, "加载访客体验页失败，请稍后重试") });
      },
      onFinally: () => emit({ loading: false })
    });
  }

  async function replayPendingRefreshIfIdle(): Promise<void> {
    if (disposed || state.phase !== "idle" || !pendingRefresh) {
      return;
    }
    pendingRefresh = false;
    await loadLanding();
  }

  async function executeClaimTrialPass(): Promise<void> {
    const childNickname = state.pass.passChildNickname.trim();
    const schoolName = state.pass.passSchoolName.trim();
    const campusId = selectedCampusId;
    const visitDate = state.pass.plannedVisitDate.trim();

    if (!childNickname) {
      emit({}, { passErrorMessage: "请填写孩子小名或昵称" });
      return;
    }
    if (!schoolName) {
      emit({}, { passErrorMessage: "请填写孩子就读小学名称" });
      return;
    }
    if (!campusId) {
      emit({}, { passErrorMessage: "暂无可预约校区，请联系校区老师" });
      return;
    }

    const referral = buildReferralInput();
    await mutationController.run({
      getContextKey: () => contextKey(),
      onStart: () =>
        emit({ phase: "claiming" }, { passErrorMessage: "", passNoticeMessage: "" }),
      task: () =>
        ports.backend.claimTrialPass({
          child_nickname: childNickname,
          school_name: schoolName,
          grade: state.pass.passGrade,
          campus_id: campusId,
          planned_visit_date: visitDate,
          referral_code: referral?.referral_code,
          scene: referral?.scene,
          referrer_parent_id: referral?.referrer_parent_id,
          referrer_student_id: referral?.referrer_student_id
        }),
      onSuccess: ({ lead, trial_pass }) => {
        rawTrialPasses = [trial_pass, ...rawTrialPasses.filter((p) => p.id !== trial_pass.id)];
        emit(
          { referrer: lead.referrer || state.referrer },
          {
            viewPasses: decorateTrialPasses(rawTrialPasses),
            showClaimFormWhenHasPass: false,
            passChildNickname: "",
            passNoticeMessage: `电子《试托体验卡》领取成功！核销码 ${trial_pass.code}，已实时同步校区管理员。`
          }
        );
        ports.device.toast("《试托体验卡》领取成功");
      },
      onError: (error) => {
        emit(
          {},
          {
            passErrorMessage: formatApiError(
              error,
              "领取《试托体验卡》失败，请检查填写信息后重试"
            )
          }
        );
      },
      onFinally: () => emit({ phase: "idle" })
    });
  }

  async function handlePhoneAuth(
    phoneCode: string | undefined,
    origin: "diagnosis" | "trial_pass"
  ): Promise<void> {
    if (!phoneCode) {
      if (origin === "trial_pass") {
        emit(
          {},
          { passErrorMessage: "您取消了手机号授权，授权后即可立即领取电子《试托体验卡》" }
        );
      } else {
        emit({
          errorMessage: "您取消了手机号授权，授权后即可体验免费 AI 诊断并领取试托卡"
        });
      }
      return;
    }

    if (state.phase !== "idle") {
      return;
    }

    const referral = buildReferralInput();
    let shouldNotifySessionChanged = false;
    let shouldAutoClaim = false;

    await mutationController.run({
      getContextKey: () => contextKey(),
      onStart: () =>
        emit(
          {
            phase: "authorizing",
            authorizing: true,
            errorMessage: "",
            noticeMessage: ""
          },
          { passErrorMessage: "", passNoticeMessage: "" }
        ),
      task: () => ports.backend.loginWithPhone(phoneCode, referral),
      onSuccess: (session) => {
        shouldNotifySessionChanged = true;
        if (session.user.active_role !== "guest") {
          ports.device.toast(`欢迎回来，已进入${session.user.active_role_label}`);
          return;
        }

        if (origin === "trial_pass") {
          if (hasFilledClaimForm()) {
            shouldAutoClaim = true;
            emit(
              { authenticated: true, phoneMasked: session.user.masked_phone },
              { passNoticeMessage: "手机号授权成功！" }
            );
          } else {
            emit(
              { authenticated: true, phoneMasked: session.user.masked_phone },
              {
                passNoticeMessage:
                  "手机号授权成功！请补充孩子小名与就读小学后点击下方按钮立即领卡。"
              }
            );
          }
        } else {
          emit({
            authenticated: true,
            phoneMasked: session.user.masked_phone,
            noticeMessage:
              "手机号授权成功！现在可以拍照免费体验 AI 诊断，或直接领取线下《试托体验卡》。"
          });
        }
      },
      onError: (error) => {
        const msg = formatApiError(error, "手机号授权失败，请稍后重试");
        if (origin === "trial_pass") {
          emit({}, { passErrorMessage: msg });
        } else {
          emit({ errorMessage: msg });
        }
      },
      onFinally: () => {
        // Stay locked in "claiming" when immediately transitioning into auto-claim so no
        // interleaved refresh can race between login and TrialPass creation.
        emit({
          authorizing: false,
          phase: shouldAutoClaim ? "claiming" : "idle"
        });
      }
    });

    if (shouldAutoClaim && !disposed) {
      await executeClaimTrialPass();
    }

    if (shouldNotifySessionChanged && !disposed) {
      // Clear any queued onShow refresh because workspace sessionchanged will trigger a fresh sync.
      pendingRefresh = false;
      callbacks.onSessionChanged();
      return;
    }

    await replayPendingRefreshIfIdle();
  }

  async function handleUploadDiagnosis(): Promise<void> {
    if (!state.authenticated) {
      emit({ errorMessage: "请先完成上方微信手机号一键授权，再拍照上传错题" });
      return;
    }
    if (state.quotaExhausted) {
      focusTrialPass();
      return;
    }
    if (state.phase !== "idle") {
      return;
    }

    // Lock phase BEFORE opening wx.chooseMedia so Page.onShow -> syncRoute defers cleanly.
    emit({ phase: "uploading", busy: true, errorMessage: "", noticeMessage: "" });

    let tempFilePath: string | null = null;
    try {
      tempFilePath = await ports.device.chooseImage();
    } catch {
      tempFilePath = null;
    }

    if (!tempFilePath || disposed) {
      emit({ phase: "idle", busy: false });
      await replayPendingRefreshIfIdle();
      return;
    }

    const grade = state.selectedGrade;
    const referral = buildReferralInput();

    await mutationController.run({
      getContextKey: () => contextKey(),
      task: () =>
        ports.backend.uploadDiagnosis({
          filePath: tempFilePath!,
          child_grade: grade,
          referral
        }),
      onSuccess: ({ lead, diagnosis }) => {
        const nextList = [diagnosis, ...state.diagnoses.filter((d) => d.id !== diagnosis.id)];
        emit(
          {
            usedCount: lead.diagnosis_used_count,
            quotaLimit: lead.diagnosis_quota_limit,
            remainingQuota: lead.remaining_quota,
            quotaExhausted: lead.quota_exhausted,
            referrer: lead.referrer || state.referrer,
            diagnoses: nextList,
            noticeMessage:
              diagnosis.status === "succeeded"
                ? `AI 错题诊断完成！当前剩余免费体验 ${lead.remaining_quota}/${lead.diagnosis_quota_limit} 次。`
                : diagnosis.status === "failed"
                  ? diagnosis.error_message || "诊断未能完成，请更换清晰照片重试。"
                  : "错题照片已加密上传，AI 正在为您分析薄弱知识点与错因..."
          },
          lead.quota_exhausted ? { highlighted: true } : undefined
        );
        if (diagnosis.status === "queued" || diagnosis.status === "processing") {
          schedulePollDiagnosis(diagnosis.id);
        }
      },
      onError: (error) => {
        if (isQuotaExhaustedError(error)) {
          emit(
            {
              remainingQuota: 0,
              usedCount: state.quotaLimit,
              quotaExhausted: true,
              errorMessage: error.message
            },
            { highlighted: true }
          );
          return;
        }
        emit({ errorMessage: formatApiError(error, "上传错题照片失败，请重试") });
      },
      onFinally: () => emit({ phase: "idle", busy: false })
    });

    await replayPendingRefreshIfIdle();
  }

  function focusTrialPass(): void {
    emit(
      { noticeMessage: "请在下方填写孩子信息，一键领取带电子核销码的《试托体验卡》。" },
      { highlighted: true }
    );
    ports.device.scrollTo("#ge-trial-pass-card");
  }

  return {
    getState() {
      return state;
    },

    async syncRoute(nextRoute: GuestRouteInput): Promise<void> {
      route = { ...nextRoute };
      if (state.phase !== "idle") {
        pendingRefresh = true;
        return;
      }
      await loadLanding();
    },

    async dispatch(action: GuestAction): Promise<void> {
      if (disposed) {
        return;
      }
      switch (action.type) {
        case "diagnosisPhoneAuth":
          await handlePhoneAuth(action.phoneCode, "diagnosis");
          return;

        case "passPhoneAuth":
          await handlePhoneAuth(action.phoneCode, "trial_pass");
          return;

        case "diagnosisGrade":
          if (action.grade >= 1 && action.grade <= 6) {
            emit({ selectedGrade: action.grade }, { passGrade: action.grade });
          }
          return;

        case "diagnosisUpload":
          await handleUploadDiagnosis();
          return;

        case "diagnosisPreviewPhoto":
          if (action.url) {
            ports.device.previewImage(action.url);
          }
          return;

        case "focusTrialPass":
          focusTrialPass();
          return;

        case "passGrade":
          if (action.grade >= 1 && action.grade <= 6) {
            emit({}, { passGrade: action.grade, passErrorMessage: "" });
          }
          return;

        case "passField":
          if (action.field === "childNickname") {
            emit({}, { passChildNickname: action.value, passErrorMessage: "" });
          } else if (action.field === "schoolName") {
            emit({}, { passSchoolName: action.value, passErrorMessage: "" });
          } else if (action.field === "plannedVisitDate") {
            emit(
              {},
              {
                plannedVisitDate: action.value || state.pass.plannedVisitDate,
                passErrorMessage: ""
              }
            );
          }
          return;

        case "passCampus": {
          const campus = campuses[action.index];
          if (campus) {
            selectedCampusId = campus.id;
            emit({}, { selectedCampusIndex: action.index, passErrorMessage: "" });
          }
          return;
        }

        case "passToggleExtraForm":
          emit(
            {},
            {
              showClaimFormWhenHasPass: !state.pass.showClaimFormWhenHasPass,
              passErrorMessage: "",
              passNoticeMessage: ""
            }
          );
          return;

        case "passCopyCode":
          if (action.code) {
            await ports.device.copyText(action.code);
            ports.device.toast(`核销码 ${action.code} 已复制`);
          }
          return;

        case "passClaim":
          if (!state.authenticated) {
            emit({}, { passErrorMessage: "请先一键授权微信手机号，再领取电子《试托体验卡》" });
            return;
          }
          if (state.phase !== "idle") {
            return;
          }
          await executeClaimTrialPass();
          await replayPendingRefreshIfIdle();
          return;
      }
    },

    dispose(): void {
      disposed = true;
      pendingRefresh = false;
      landingController.dispose();
      mutationController.dispose();
    }
  };
}
