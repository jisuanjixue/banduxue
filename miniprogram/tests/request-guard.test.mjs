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
const outDir = fs.mkdtempSync(path.join(os.tmpdir(), "banduxue-rg-test-"));

// Compile utils/request-guard.ts into a fresh OS temp directory (no build artifacts left in repo)
const tscBin = path.join(projectRoot, "node_modules", ".bin", "tsc");
execFileSync(
  tscBin,
  [
    path.join(projectRoot, "utils", "request-guard.ts"),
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
const { ScopedAsyncController, getComponentAsyncController } = require(
  path.join(outDir, "utils", "request-guard.js")
);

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

function delay(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

test("ScopedAsyncController drops stale run() results after rapid contextKey switch", async () => {
  const controller = new ScopedAsyncController();
  let currentStudent = "student-A";
  const applied = [];
  const finalized = [];

  const reqA = createDeferred();
  const reqB = createDeferred();

  const runA = controller.run({
    getContextKey: () => currentStudent,
    task: () => reqA.promise,
    onSuccess: (val) => applied.push(val),
    onFinally: () => finalized.push("A")
  });

  currentStudent = "student-B";
  const runB = controller.run({
    getContextKey: () => currentStudent,
    task: () => reqB.promise,
    onSuccess: (val) => applied.push(val),
    onFinally: () => finalized.push("B")
  });

  // Resolve B first, then stale A arrives later
  reqB.resolve("data-B");
  await runB;
  reqA.resolve("data-A");
  await runA;

  assert.deepEqual(applied, ["data-B"]);
  assert.deepEqual(finalized, ["B"]);
});

test("ScopedAsyncController cancels in-flight poll() when a mutation run() starts, and preserves run().onFinally when onSuccess starts poll()", async () => {
  const controller = new ScopedAsyncController();
  const contextKey = () => "visible:42";
  const pollTick = createDeferred();
  const appliedTicks = [];
  let busy = false;
  let completedPoll = false;

  // Start an initial poll that hangs mid-tick
  controller.poll({
    getContextKey: contextKey,
    intervalMs: 5,
    maxAttempts: 5,
    tick: () => pollTick.promise,
    shouldContinue: () => true,
    onTick: (v) => appliedTicks.push(v)
  });

  await delay(15);

  // Start a mutation run() whose onSuccess kicks off a fresh poll
  await controller.run({
    getContextKey: contextKey,
    onStart: () => {
      busy = true;
    },
    task: async () => "generated",
    onSuccess: () => {
      controller.poll({
        getContextKey: contextKey,
        intervalMs: 5,
        maxAttempts: 5,
        tick: async () => "ready",
        shouldContinue: (status) => status !== "ready",
        onComplete: () => {
          completedPoll = true;
        }
      });
    },
    onFinally: () => {
      busy = false;
    }
  });

  // Resolve the superseded old poll tick — MUST be ignored
  pollTick.resolve("stale-poll-data");
  await delay(25);

  assert.equal(busy, false, "run().onFinally must still reset busy even when onSuccess starts poll()");
  assert.deepEqual(appliedTicks, [], "superseded poll tick must be dropped");
  assert.equal(completedPoll, true, "new poll started inside onSuccess must complete normally");
});

test("ScopedAsyncController dispose() stops active timers and drops in-flight callbacks", async () => {
  const instance = {};
  const controller = getComponentAsyncController(instance);
  let visible = true;
  let tickCount = 0;
  let runApplied = false;
  const inflight = createDeferred();

  const runPromise = controller.run({
    getContextKey: () => (visible ? "open:7" : ""),
    task: () => inflight.promise,
    onSuccess: () => {
      runApplied = true;
    }
  });

  controller.poll({
    getContextKey: () => (visible ? "open:7" : ""),
    intervalMs: 10,
    maxAttempts: 10,
    tick: async () => {
      tickCount += 1;
      return "still-running";
    },
    shouldContinue: () => true
  });

  await delay(5);
  visible = false;
  controller.dispose();
  inflight.resolve("late-response");
  await runPromise;
  await delay(30);

  assert.equal(runApplied, false);
  assert.equal(tickCount, 0);
});

test("ScopedAsyncController enforces maxAttempts and invokes onTimeout()", async () => {
  const controller = new ScopedAsyncController();
  let ticks = 0;
  let timedOut = false;

  controller.poll({
    getContextKey: () => "student:9",
    intervalMs: 5,
    maxAttempts: 3,
    tick: async () => {
      ticks += 1;
      return "processing";
    },
    shouldContinue: () => true,
    onTimeout: () => {
      timedOut = true;
    }
  });

  await delay(60);

  assert.equal(ticks, 3);
  assert.equal(timedOut, true);
});
