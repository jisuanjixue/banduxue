import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import { createRequire } from "node:module";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..");
const outDir = fs.mkdtempSync(path.join(os.tmpdir(), "banduxue-guest-flow-test-"));

// Compile modules/guest-flow.ts (with its pure dependencies) into a fresh OS temp directory
const tscBin = path.join(projectRoot, "node_modules", ".bin", "tsc");
execFileSync(
  tscBin,
  [
    path.join(projectRoot, "modules", "guest-flow.ts"),
    "--outDir",
    outDir,
    "--module",
    "CommonJS",
    "--target",
    "ES2020",
    "--moduleResolution",
    "Node",
    "--esModuleInterop",
    "--strict",
    "--skipLibCheck",
    "--types",
    "miniprogram-api-typings"
  ],
  { cwd: projectRoot, stdio: "pipe" }
);

const require = createRequire(import.meta.url);
const { createGuestFlow } = require(path.join(outDir, "modules", "guest-flow.js"));

test.after(() => {
  fs.rmSync(outDir, { recursive: true, force: true });
});

function createDeferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

function buildLanding(overrides = {}) {
  return {
    authenticated: false,
    phone_masked: null,
    quota_limit: 2,
    used_count: 0,
    remaining_quota: 2,
    quota_exhausted: false,
    referrer: {
      referral_code: "REF01",
      student_nickname: "乐乐",
      relation_label: "妈妈",
      campus_name: "东门校区",
      referrer_display_name: "乐乐妈妈",
      endorsement_label: "同班家长推荐 · 乐乐妈妈邀您体验"
    },
    lead: null,
    diagnoses: [],
    campuses: [
      { id: 10, name: "东门校区", address: "育才路88号", contact_phone: "020-8888" },
      { id: 20, name: "西门校区", address: "学院路66号", contact_phone: "020-6666" }
    ],
    default_campus_id: 20,
    trial_passes: [],
    ...overrides
  };
}

function buildTrialPass(overrides = {}) {
  return {
    id: 501,
    code: "TP8K3M9Q",
    status: "issued",
    status_label: "待到店",
    child_nickname: "糖糖",
    school_name: "实验小学",
    grade: 3,
    grade_label: "3年级",
    campus_id: 20,
    campus_name: "西门校区",
    campus_address: "学院路66号",
    campus_contact_phone: "020-6666",
    planned_visit_date: "2026-12-12",
    masked_phone: "139****2222",
    referrer: null,
    redeemed_at: null,
    converted_at: null,
    created_at: "2026-12-11T10:00:00Z",
    created_time_label: "12-11 10:00",
    ...overrides
  };
}

function createHarness(backendOverrides = {}, deviceOverrides = {}, options = {}) {
  const events = [];
  const patches = [];
  const toasts = [];
  const scrolls = [];
  let pendingReferral = null;

  const backend = {
    async fetchLanding(ref) {
      events.push({ type: "landing", ref });
      return buildLanding();
    },
    async loginWithPhone(code, ref) {
      events.push({ type: "login", code, ref });
      return {
        token: "tok_guest",
        user: {
          id: 99,
          active_role: "guest",
          active_role_label: "访客家长",
          masked_phone: "139****2222"
        }
      };
    },
    async uploadDiagnosis(params) {
      events.push({ type: "upload", params });
      return {
        lead: {
          id: 1,
          phone_number: "13911112222",
          masked_phone: "139****2222",
          diagnosis_used_count: 1,
          diagnosis_quota_limit: 2,
          remaining_quota: 1,
          quota_exhausted: false,
          referrer: null
        },
        diagnosis: {
          id: 700,
          status: "succeeded",
          status_label: "诊断完成",
          child_grade: params.child_grade,
          subject: "数学",
          weak_knowledge_points: ["两位数乘法进位"],
          mistake_summary: "竖式进位漏加",
          cause_analysis: "计算习惯不稳",
          home_guidance: "每天口算 5 分钟",
          error_code: null,
          error_message: null,
          source_photo: null,
          created_at: "2026-12-11T10:00:00Z",
          completed_at: "2026-12-11T10:00:05Z",
          time_label: "10:00"
        }
      };
    },
    async fetchDiagnosis(id) {
      events.push({ type: "fetchDiagnosis", id });
      throw new Error("unexpected fetchDiagnosis");
    },
    async claimTrialPass(input) {
      events.push({ type: "claim", input });
      return {
        lead: {
          id: 1,
          phone_number: "13911112222",
          masked_phone: "139****2222",
          diagnosis_used_count: 0,
          diagnosis_quota_limit: 2,
          remaining_quota: 2,
          quota_exhausted: false,
          referrer: null
        },
        trial_pass: buildTrialPass({
          child_nickname: input.child_nickname,
          school_name: input.school_name,
          grade: input.grade,
          campus_id: input.campus_id
        })
      };
    },
    getPendingReferral() {
      return pendingReferral;
    },
    clearPendingReferral() {
      events.push({ type: "clearPendingReferral" });
      pendingReferral = null;
    },
    ...backendOverrides
  };

  const device = {
    async chooseImage() {
      events.push({ type: "chooseImage" });
      return "/tmp/homework.jpg";
    },
    async copyText(text) {
      events.push({ type: "copyText", text });
    },
    toast(title) {
      toasts.push(title);
    },
    scrollTo(selector) {
      scrolls.push(selector);
    },
    previewImage(url) {
      events.push({ type: "previewImage", url });
    },
    ...deviceOverrides
  };

  const flow = createGuestFlow(
    { backend, device },
    {
      onStateChange(_state, patch) {
        patches.push(patch);
      },
      onSessionChanged() {
        events.push({ type: "sessionChanged" });
      }
    },
    { now: () => new Date("2026-12-11T09:00:00"), ...options }
  );

  return {
    flow,
    events,
    patches,
    toasts,
    scrolls,
    setPendingReferral(ref) {
      pendingReferral = ref;
    }
  };
}

test("GuestFlow enforces strict login -> auto-claim -> sessionChanged ordering and blocks interleaved syncRoute", async () => {
  const claimDeferred = createDeferred();
  const h = createHarness({
    claimTrialPass(input) {
      h.events.push({ type: "claimStart", input });
      return claimDeferred.promise;
    }
  });

  await h.flow.syncRoute({ refreshNonce: 0, referralCode: "REF01", referralScene: "" });
  assert.equal(h.flow.getState().pass.selectedCampusIndex, 1); // default_campus_id: 20

  await h.flow.dispatch({ type: "passField", field: "childNickname", value: "糖糖" });
  await h.flow.dispatch({ type: "passField", field: "schoolName", value: "实验小学" });

  // Start phone auth from filled TrialPass card
  const authPromise = h.flow.dispatch({ type: "passPhoneAuth", phoneCode: "wx_phone_ok" });

  // Wait a microtask for login to resolve and claim to start
  await Promise.resolve();
  await Promise.resolve();
  assert.equal(h.flow.getState().phase, "claiming");

  // Interleaved Page.onShow -> syncRoute MUST NOT call fetchLanding while claim is in flight
  await h.flow.syncRoute({ refreshNonce: 1, referralCode: "REF01", referralScene: "" });
  assert.equal(
    h.events.filter((e) => e.type === "landing").length,
    1,
    "interleaved syncRoute must defer while claiming"
  );
  assert.equal(
    h.events.filter((e) => e.type === "sessionChanged").length,
    0,
    "sessionChanged must wait until auto-claim settles"
  );

  // Resolve claim
  claimDeferred.resolve({
    lead: {
      id: 1,
      phone_number: "13911112222",
      masked_phone: "139****2222",
      diagnosis_used_count: 2,
      diagnosis_quota_limit: 2,
      remaining_quota: 0,
      quota_exhausted: true,
      referrer: null
    },
    trial_pass: buildTrialPass()
  });
  await authPromise;

  const order = h.events.map((e) => e.type);
  assert.deepEqual(order, ["landing", "login", "claimStart", "sessionChanged"]);
  assert.equal(h.flow.getState().phase, "idle");
  assert.equal(h.flow.getState().pass.viewPasses.length, 1);
  assert.ok(
    h.flow.getState().pass.viewPasses[0].barcode_uri.startsWith("data:image/svg+xml;charset=utf-8,")
  );
  assert.equal(h.flow.getState().pass.passChildNickname, "");
});

test("GuestFlow skips auto-claim and exits immediately when phone auth upgrades role to Parent/Manager", async () => {
  const h = createHarness({
    async loginWithPhone(code) {
      h.events.push({ type: "login", code });
      return {
        token: "tok_parent",
        user: {
          id: 7,
          active_role: "parent",
          active_role_label: "家长端",
          masked_phone: "138****0001"
        }
      };
    }
  });

  await h.flow.syncRoute({ refreshNonce: 0, referralCode: "", referralScene: "" });
  await h.flow.dispatch({ type: "passField", field: "childNickname", value: "乐乐" });
  await h.flow.dispatch({ type: "passField", field: "schoolName", value: "育才小学" });
  await h.flow.dispatch({ type: "passPhoneAuth", phoneCode: "wx_parent_code" });

  assert.deepEqual(
    h.events.map((e) => e.type),
    ["landing", "login", "sessionChanged"]
  );
  assert.ok(h.toasts.some((t) => t.includes("家长端")));
});

test("GuestFlow defers Page.onShow syncRoute during chooseImage() and replays landing once idle", async () => {
  const pickerDeferred = createDeferred();
  const h = createHarness(
    {
      async fetchLanding() {
        h.events.push({ type: "landing" });
        return buildLanding({ authenticated: true, phone_masked: "139****2222" });
      }
    },
    {
      chooseImage() {
        h.events.push({ type: "chooseImage" });
        return pickerDeferred.promise;
      }
    }
  );

  await h.flow.syncRoute({ refreshNonce: 0, referralCode: "", referralScene: "" });
  const uploadPromise = h.flow.dispatch({ type: "diagnosisUpload" });
  assert.equal(h.flow.getState().phase, "uploading");

  // Simulate WeChat Page.onShow firing refreshNonce while camera/album picker is open
  await h.flow.syncRoute({ refreshNonce: 1, referralCode: "", referralScene: "" });
  assert.equal(h.events.filter((e) => e.type === "landing").length, 1);

  // User cancels picker -> phase returns to idle and deferred landing refresh replays
  pickerDeferred.resolve(null);
  await uploadPromise;

  assert.equal(h.flow.getState().phase, "idle");
  assert.equal(h.events.filter((e) => e.type === "landing").length, 2);
});

test("GuestFlow polls queued diagnosis to completion and preserves TrialPass draft when quota exhausts", async () => {
  let pollCount = 0;
  const h = createHarness(
    {
      async fetchLanding() {
        return buildLanding({ authenticated: true, phone_masked: "139****2222", remaining_quota: 1, used_count: 1 });
      },
      async uploadDiagnosis() {
        return {
          lead: {
            id: 1,
            phone_number: "13911112222",
            masked_phone: "139****2222",
            diagnosis_used_count: 2,
            diagnosis_quota_limit: 2,
            remaining_quota: 0,
            quota_exhausted: true,
            referrer: null
          },
          diagnosis: {
            id: 901,
            status: "queued",
            status_label: "AI 解析中",
            child_grade: 3,
            subject: null,
            weak_knowledge_points: [],
            mistake_summary: null,
            cause_analysis: null,
            home_guidance: null,
            error_code: null,
            error_message: null,
            source_photo: null,
            created_at: null,
            completed_at: null,
            time_label: "刚刚"
          }
        };
      },
      async fetchDiagnosis(id) {
        pollCount += 1;
        return {
          lead: {
            id: 1,
            phone_number: "13911112222",
            masked_phone: "139****2222",
            diagnosis_used_count: 2,
            diagnosis_quota_limit: 2,
            remaining_quota: 0,
            quota_exhausted: true,
            referrer: null
          },
          diagnosis: {
            id,
            status: "succeeded",
            status_label: "诊断完成",
            child_grade: 3,
            subject: "语文",
            weak_knowledge_points: ["形近字辨析"],
            mistake_summary: "偏旁混淆",
            cause_analysis: "审题偏快",
            home_guidance: "睡前听写 3 分钟",
            error_code: null,
            error_message: null,
            source_photo: null,
            created_at: null,
            completed_at: null,
            time_label: "刚刚"
          }
        };
      }
    },
    {},
    { pollIntervalMs: 10, pollMaxAttempts: 5 }
  );

  await h.flow.syncRoute({ refreshNonce: 0, referralCode: "", referralScene: "" });
  await h.flow.dispatch({ type: "passField", field: "childNickname", value: "未提交小名" });
  await h.flow.dispatch({ type: "diagnosisUpload" });

  // Wait for fast 10ms poll to finish
  await new Promise((r) => setTimeout(r, 40));

  const state = h.flow.getState();
  assert.equal(pollCount, 1);
  assert.equal(state.quotaExhausted, true);
  assert.equal(state.pass.highlighted, true);
  assert.equal(state.diagnoses[0].status, "succeeded");
  // Draft input stays completely intact across quotaExhausted flip
  assert.equal(state.pass.passChildNickname, "未提交小名");
  h.flow.dispose();
});

test("GuestFlow prioritizes pending referral over launch params and clears rejected unauthenticated referrals", async () => {
  const h = createHarness({
    async fetchLanding(ref) {
      h.events.push({ type: "landing", ref });
      return buildLanding({ authenticated: false, referrer: null });
    }
  });

  h.setPendingReferral({ referral_code: "FIRST_LOCKED" });
  await h.flow.syncRoute({ refreshNonce: 0, referralCode: "LATER_PARAM", referralScene: "" });

  assert.equal(h.events[0].ref.referral_code, "FIRST_LOCKED");
  assert.ok(h.events.some((e) => e.type === "clearPendingReferral"));
});
