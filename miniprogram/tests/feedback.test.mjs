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
const outDir = fs.mkdtempSync(path.join(os.tmpdir(), "banduxue-feedback-test-"));

// Compile utils/feedback.ts into a fresh OS temp directory with strict flags
const tscBin = path.join(projectRoot, "node_modules", ".bin", "tsc");
execFileSync(
  tscBin,
  [
    path.join(projectRoot, "utils", "feedback.ts"),
    "--rootDir",
    projectRoot,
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
    "--noUnusedLocals",
    "--noUnusedParameters",
    "--skipLibCheck",
    "--types",
    "miniprogram-api-typings"
  ],
  { cwd: projectRoot, stdio: "pipe" }
);

const require = createRequire(import.meta.url);
const feedbackModule = require(path.join(outDir, "utils", "feedback.js"));
const { createFeedbackGateway, FEEDBACK_SELECTORS, FEEDBACK_Z_INDEX } = feedbackModule;

test.after(() => {
  fs.rmSync(outDir, { recursive: true, force: true });
});

function createWxStub() {
  const toasts = [];
  const modals = [];
  return {
    toasts,
    modals,
    api: {
      showToast: (opts) => toasts.push(opts),
      showModal: (opts) => modals.push(opts)
    }
  };
}

test("FEEDBACK_SELECTORS and FEEDBACK_Z_INDEX stay strictly above overlay-sheet top tier (500)", () => {
  assert.deepEqual(FEEDBACK_SELECTORS, {
    toast: "#t-toast",
    message: "#t-message",
    dialog: "#t-dialog"
  });
  assert.ok(FEEDBACK_Z_INDEX.dialog > 500);
  assert.ok(FEEDBACK_Z_INDEX.toast > FEEDBACK_Z_INDEX.dialog);
  assert.ok(FEEDBACK_Z_INDEX.message > FEEDBACK_Z_INDEX.toast);
});

test("showToast delegates to mounted #t-toast without triggering native wx.showToast", () => {
  const calls = [];
  const toastNode = {
    show: (payload) => calls.push(payload)
  };
  const wxStub = createWxStub();
  const gateway = createFeedbackGateway({
    getCurrentPages: () => [
      { selectComponent: (sel) => (sel === "#t-toast" ? toastNode : null) }
    ],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });

  gateway.showToast("已保存");
  gateway.showToast({ message: "学员档案已保存", theme: "success", duration: 1500 });
  gateway.showToast({ message: "请先选择学员", theme: "warning" });
  gateway.showToast({ message: "保存失败", theme: "error" });
  gateway.showToast({ message: "加载中", theme: "loading", preventScrollThrough: true });

  assert.equal(wxStub.toasts.length, 0);
  assert.deepEqual(calls, [
    { message: "已保存", duration: 2000 },
    { message: "学员档案已保存", duration: 1500, theme: "success" },
    { message: "请先选择学员", duration: 2000, theme: "warning" },
    { message: "保存失败", duration: 2000, theme: "error" },
    { message: "加载中", duration: 2000, theme: "loading", preventScrollThrough: true }
  ]);
  assert.equal("theme" in calls[0], false, "plain text toast must omit theme to avoid CDN icon font");
  assert.equal("icon" in calls[0], false, "plain text toast must omit icon to avoid CDN icon font");
});

test("queueToast defers delivery until flushPendingToast across reLaunch, consumes once, and overwrites stale entry", () => {
  const outgoingCalls = [];
  const incomingCalls = [];
  let activeToastNode = { show: (payload) => outgoingCalls.push(payload) };
  const wxStub = createWxStub();
  const gateway = createFeedbackGateway({
    getCurrentPages: () => [
      { selectComponent: (sel) => (sel === "#t-toast" ? activeToastNode : null) }
    ],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });

  // Flushing with nothing queued is a no-op
  assert.equal(gateway.flushPendingToast(), false);

  // Queueing on the outgoing page must NOT render immediately; latest call wins
  gateway.queueToast("旧提示");
  gateway.queueToast("已切换至辅导老师");
  assert.equal(outgoingCalls.length, 0);
  assert.equal(wxStub.toasts.length, 0);

  // Simulate reLaunch finishing on workspace page
  activeToastNode = { show: (payload) => incomingCalls.push(payload) };
  assert.equal(gateway.flushPendingToast(), true);
  assert.deepEqual(incomingCalls, [{ message: "已切换至辅导老师", duration: 2000 }]);

  // Subsequent flush does not replay the consumed toast
  assert.equal(gateway.flushPendingToast(), false);
  assert.equal(incomingCalls.length, 1);

  // If destination page has no mounted #t-toast, flush safely falls back to native wx.showToast
  activeToastNode = null;
  gateway.queueToast({ message: "绑定成功，已进入家长视角", duration: 1800 });
  assert.equal(gateway.flushPendingToast(), true);
  assert.deepEqual(wxStub.toasts, [
    { title: "绑定成功，已进入家长视角", icon: "none", duration: 1800, mask: false }
  ]);
  assert.equal(gateway.flushPendingToast(), false);

  // Removed speculative wrapper helpers stay absent from both gateway and module exports
  for (const removed of ["showSuccessToast", "showWarningToast", "showErrorToast", "hideToast"]) {
    assert.equal(removed in gateway, false, `gateway should not expose unused ${removed}`);
    assert.equal(removed in feedbackModule, false, `module should not export unused ${removed}`);
  }
});

test("showToast falls back safely to wx.showToast when page/node is missing or throws", () => {
  const wxStub = createWxStub();

  const emptyStack = createFeedbackGateway({
    getCurrentPages: () => [],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });
  emptyStack.showToast("空页面栈提示");
  emptyStack.showToast({ message: "警示映射为无图标", theme: "warning" });
  emptyStack.showToast({ message: "成功", theme: "success" });

  const brokenPage = createFeedbackGateway({
    getCurrentPages: () => [
      {
        selectComponent: () => {
          throw new Error("not ready");
        }
      }
    ],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });
  brokenPage.showToast({ message: "节点异常", theme: "error" });

  const brokenNode = createFeedbackGateway({
    getCurrentPages: () => [
      {
        selectComponent: () => ({
          show: () => {
            throw new Error("render error");
          }
        })
      }
    ],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });
  brokenNode.showToast({ message: "调用抛错", duration: 3000, preventScrollThrough: true });

  assert.deepEqual(wxStub.toasts, [
    { title: "空页面栈提示", icon: "none", duration: 2000, mask: false },
    { title: "警示映射为无图标", icon: "none", duration: 2000, mask: false },
    { title: "成功", icon: "success", duration: 2000, mask: false },
    { title: "节点异常", icon: "error", duration: 2000, mask: false },
    { title: "调用抛错", icon: "none", duration: 3000, mask: true }
  ]);
  // Never throws even when wx is completely unavailable
  const noWx = createFeedbackGateway({
    getCurrentPages: () => [],
    getApp: () => undefined,
    getWx: () => undefined
  });
  assert.doesNotThrow(() => noWx.showToast("静默环境不抛错"));
});

test("showMessage delegates to #t-message with dynamic navbar-clearing offset and falls back on missing node", () => {
  const received = [];
  const messageNode = {
    setMessage: (payload, theme) => received.push({ payload, theme })
  };
  const wxStub = createWxStub();

  const gateway = createFeedbackGateway({
    getCurrentPages: () => [
      { selectComponent: (sel) => (sel === "#t-message" ? messageNode : null) }
    ],
    getApp: () => ({ globalData: { statusBarHeight: 47, navBarHeight: 44 } }),
    getWx: () => wxStub.api
  });
  gateway.showMessage({ content: "网络已恢复", theme: "success", duration: 2500 });

  const defaultOffsetGateway = createFeedbackGateway({
    getCurrentPages: () => [
      { selectComponent: (sel) => (sel === "#t-message" ? messageNode : null) }
    ],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });
  defaultOffsetGateway.showMessage("默认偏移提示");

  assert.deepEqual(received, [
    {
      theme: "success",
      payload: {
        content: "网络已恢复",
        duration: 2500,
        single: true,
        offset: ["99px", "28rpx"],
        zIndex: FEEDBACK_Z_INDEX.message
      }
    },
    {
      theme: "info",
      payload: {
        content: "默认偏移提示",
        duration: 3000,
        single: true,
        offset: ["72px", "28rpx"],
        zIndex: FEEDBACK_Z_INDEX.message
      }
    }
  ]);
  assert.equal(wxStub.toasts.length, 0);

  // Missing node falls back to wx.showToast
  const fallbackGateway = createFeedbackGateway({
    getCurrentPages: () => [{ selectComponent: () => null }],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });
  fallbackGateway.showMessage({ content: "回退消息", theme: "warning" });
  assert.deepEqual(wxStub.toasts, [
    { title: "回退消息", icon: "none", duration: 3000, mask: false }
  ]);
});

test("showConfirm delegates to #t-dialog, resolves booleans, cleans up handlers, and supersedes overlap", async () => {
  const states = [];
  const dialogNode = {
    properties: { title: "旧标题" },
    setData(data) {
      states.push(data);
    }
  };
  const wxStub = createWxStub();
  const gateway = createFeedbackGateway({
    getCurrentPages: () => [
      { selectComponent: (sel) => (sel === "#t-dialog" ? dialogNode : null) }
    ],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });

  // 1) Destructive confirm resolves true and clears handlers
  const p1 = gateway.showConfirm({
    title: "确认移除家庭成员",
    content: "移除后对方将不再收到通知与日报。",
    confirmText: "确认移除",
    destructive: true
  });
  assert.equal(states.length, 1);
  assert.equal(states[0].visible, true);
  assert.equal(states[0].zIndex, FEEDBACK_Z_INDEX.dialog);
  assert.deepEqual(states[0].overlayProps, { zIndex: FEEDBACK_Z_INDEX.dialog - 1 });
  assert.equal(states[0].closeOnOverlayClick, false);
  assert.deepEqual(states[0].confirmBtn, { content: "确认移除", variant: "text", theme: "danger" });
  assert.deepEqual(states[0].cancelBtn, { content: "取消", variant: "text" });

  const confirmCb = dialogNode._onConfirm;
  const cancelCb = dialogNode._onCancel;
  confirmCb({ trigger: "confirm" });
  cancelCb({ trigger: "cancel" }); // duplicate after settle must be ignored
  assert.equal(await p1, true);
  assert.equal(dialogNode._onConfirm, undefined);
  assert.equal(dialogNode._onCancel, undefined);

  // 2) Overlapping confirm settles earlier pending promise to false
  const p2 = gateway.showConfirm({ title: "确认1", content: "内容1" });
  const p3 = gateway.showConfirm({ title: "确认到店核销", content: "内容2", confirmText: "确认核销" });
  assert.equal(await p2, false);
  assert.deepEqual(states[2].confirmBtn, { content: "确认核销", variant: "text", theme: "primary" });

  dialogNode._onCancel({ trigger: "cancel" });
  assert.equal(await p3, false);
  assert.equal(wxStub.modals.length, 0);
});

test("showConfirm falls back to wx.showModal when #t-dialog is missing, throws, or wx is unavailable", async () => {
  const wxStub = createWxStub();
  const missingDialog = createFeedbackGateway({
    getCurrentPages: () => [{ selectComponent: () => null }],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });

  const pConfirm = missingDialog.showConfirm({
    title: "确认归档学员",
    content: "归档后不再点名。",
    confirmText: "确认归档",
    destructive: true
  });
  assert.equal(wxStub.modals.length, 1);
  assert.equal(wxStub.modals[0].confirmColor, "#C83E37");
  wxStub.modals[0].success({ confirm: true, cancel: false });
  assert.equal(await pConfirm, true);

  const pCancel = missingDialog.showConfirm({
    title: "需要相册写入权限",
    content: "请允许保存图片。",
    confirmText: "去开启"
  });
  assert.equal(wxStub.modals[1].confirmColor, "#135D49");
  wxStub.modals[1].success({ confirm: false, cancel: true });
  assert.equal(await pCancel, false);

  // setData throws -> falls back to wx.showModal and resolves false on fail
  const throwingDialog = createFeedbackGateway({
    getCurrentPages: () => [
      {
        selectComponent: () => ({
          setData: () => {
            throw new Error("boom");
          }
        })
      }
    ],
    getApp: () => undefined,
    getWx: () => wxStub.api
  });
  const pFail = throwingDialog.showConfirm({ title: "异常弹窗", content: "回退" });
  assert.equal(wxStub.modals.length, 3);
  wxStub.modals[2].fail();
  assert.equal(await pFail, false);

  // No wx -> resolves false immediately without hanging or throwing
  const noWx = createFeedbackGateway({
    getCurrentPages: () => [],
    getApp: () => undefined,
    getWx: () => undefined
  });
  assert.equal(await noWx.showConfirm({ title: "无环境", content: "测试" }), false);
});

test("node resolution supports $$basePage and falls back from component context to active page", () => {
  const hits = [];
  const baseToast = { show: (p) => hits.push(`base:${p.message}`) };
  const localToast = { show: (p) => hits.push(`local:${p.message}`) };

  const gateway = createFeedbackGateway({
    getCurrentPages: () => [
      {
        selectComponent: () => null,
        $$basePage: { selectComponent: (sel) => (sel === "#t-toast" ? baseToast : null) }
      }
    ],
    getApp: () => undefined,
    getWx: () => undefined
  });

  // Child component without its own mount falls through to active page's $$basePage
  gateway.showToast({ message: "from-page", context: { selectComponent: () => null } });
  // Explicit context that owns a mount takes priority
  gateway.showToast({
    message: "from-local",
    context: { selectComponent: (sel) => (sel === "#t-toast" ? localToast : null) }
  });

  assert.deepEqual(hits, ["base:from-page", "local:from-local"]);
});
