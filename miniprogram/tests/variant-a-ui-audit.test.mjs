import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const TESTS_DIR = path.dirname(fileURLToPath(import.meta.url));
const MINIPROGRAM_ROOT = path.resolve(TESTS_DIR, "..");
const REPO_ROOT = path.resolve(MINIPROGRAM_ROOT, "..");

function walkFiles(dir, extensions) {
  const out = [];
  if (!fs.existsSync(dir)) {
    return out;
  }
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      out.push(...walkFiles(full, extensions));
    } else if (extensions.some((ext) => full.endsWith(ext))) {
      out.push(full);
    }
  }
  return out;
}

function walkMiniprogramFiles(extensions) {
  return [
    ...walkFiles(path.join(MINIPROGRAM_ROOT, "pages"), extensions),
    ...walkFiles(path.join(MINIPROGRAM_ROOT, "components"), extensions)
  ];
}

function relativeToMiniprogram(filePath) {
  return path.relative(MINIPROGRAM_ROOT, filePath).split(path.sep).join("/");
}

function hexToRelativeLuminance(hex) {
  const clean = hex.replace("#", "");
  const [r, g, b] = [0, 2, 4].map((offset) => {
    const channel = parseInt(clean.slice(offset, offset + 2), 16) / 255;
    return channel <= 0.03928 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrastRatio(fgHex, bgHex) {
  const l1 = hexToRelativeLuminance(fgHex);
  const l2 = hexToRelativeLuminance(bgHex);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

test("app.wxss defines all locked Warm Stationery semantic color tokens with WCAG AA >= 4.5:1 contrast", () => {
  const appWxss = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "app.wxss"), "utf8");
  const appJson = JSON.parse(fs.readFileSync(path.join(MINIPROGRAM_ROOT, "app.json"), "utf8"));
  assert.equal(appJson.window.backgroundColor.toUpperCase(), "#F7F5F0");

  const tokens = {};
  for (const match of appWxss.matchAll(/(--[a-z0-9-]+):\s*(#[0-9a-fA-F]{6});/g)) {
    tokens[match[1]] = match[2].toUpperCase();
  }

  assert.equal(tokens["--paper-bg"], "#F7F5F0");
  assert.equal(tokens["--surface"], "#FFFFFF");
  assert.equal(tokens["--forest-primary"], "#135D49");
  assert.equal(tokens["--forest-soft"], "#E6F2EE");
  assert.equal(tokens["--amber-warm"], "#B45309");
  assert.equal(tokens["--amber-soft"], "#FEF5E1");
  assert.equal(tokens["--coral-mistake"], "#C83E37");
  assert.equal(tokens["--coral-soft"], "#FDECEB");
  assert.equal(tokens["--ink-strong"], "#1C231F");
  assert.equal(tokens["--ink-secondary"], "#525E57");

  const contrastChecks = [
    ["--ink-strong", "--surface"],
    ["--ink-strong", "--paper-bg"],
    ["--ink-secondary", "--surface"],
    ["--ink-secondary", "--paper-bg"],
    ["--ink-secondary", "--surface-subtle"],
    ["--ink-muted", "--surface"],
    ["--ink-muted", "--paper-bg"],
    ["--ink-muted", "--surface-subtle"],
    ["--forest-primary", "--surface"],
    ["--forest-primary", "--forest-soft"],
    ["--surface", "--forest-primary"],
    ["--amber-warm", "--surface"],
    ["--amber-warm", "--amber-soft"],
    ["--amber-ink", "--amber-soft"],
    ["--coral-mistake", "--surface"],
    ["--coral-ink", "--coral-soft"],
    ["--coral-ink", "--surface-subtle"]
  ];

  for (const [fgKey, bgKey] of contrastChecks) {
    assert.ok(tokens[fgKey], `Missing token ${fgKey}`);
    assert.ok(tokens[bgKey], `Missing token ${bgKey}`);
    const ratio = contrastRatio(tokens[fgKey], tokens[bgKey]);
    assert.ok(
      ratio >= 4.5,
      `Contrast ${fgKey} (${tokens[fgKey]}) on ${bgKey} (${tokens[bgKey]}) = ${ratio.toFixed(2)}:1 (< 4.5:1)`
    );
  }

  // Global 375px horizontal overflow protection (using clip to preserve position: sticky) & tabular-nums
  assert.match(appWxss, /\.page-shell\s*\{[^}]*overflow-x:\s*clip;/s);
  assert.match(appWxss, /textarea[^\{]*\{[^}]*box-sizing:\s*border-box;/s);
  assert.match(appWxss, /\.num\s*\{[^}]*font-variant-numeric:\s*tabular-nums;/s);
});

test("all component and page WXSS files consume semantic tokens, keep >= 22rpx readability, and enforce >= 88rpx touch targets", () => {
  const wxssFiles = walkMiniprogramFiles([".wxss"]);
  assert.ok(wxssFiles.length >= 25, "Expected all Mini Program pages and components to be audited");

  const hexViolations = [];
  const smallFontViolations = [];
  const smallTouchViolations = [];
  const layoutShiftViolations = [];

  for (const file of wxssFiles) {
    const rel = relativeToMiniprogram(file);
    const content = fs.readFileSync(file, "utf8");
    const lines = content.split("\n");

    lines.forEach((line, idx) => {
      const stripped = line.replace(/var\([^)]*\)/g, "").replace(/\/\*.*?\*\//g, "");
      if (/#[0-9a-fA-F]{3,8}\b/.test(stripped)) {
        hexViolations.push(`${rel}:${idx + 1}: ${line.trim()}`);
      }
      const fontMatch = line.match(/font-size:\s*(\d+)rpx/);
      if (fontMatch && Number(fontMatch[1]) < 22) {
        smallFontViolations.push(`${rel}:${idx + 1}: ${line.trim()}`);
      }
      if (/transform:|100vw/.test(stripped)) {
        layoutShiftViolations.push(`${rel}:${idx + 1}: ${line.trim()}`);
      }
    });

    for (const block of content.split("}")) {
      const [selRaw, body] = block.split("{");
      if (!body) continue;
      const selector = selRaw.trim().split("\n").pop()?.trim() || "";
      // Pure inner visual shapes inside >=88rpx hit wrappers are exempted by -visual/-inner/-ring suffix
      if (/(?:-visual|-inner|-ring)\b/i.test(selector)) continue;
      if (/(btn|pill|tab|close|chip|action|item|toggle|remove|copy|call|pick|filter|preset|-hit\b)/i.test(selector)) {
        const hMatch = body.match(/(?:min-)?height:\s*(\d+)rpx/);
        if (hMatch && Number(hMatch[1]) < 88) {
          smallTouchViolations.push(`${rel} :: ${selector} -> ${hMatch[0]}`);
        }
      }
    }
  }

  assert.deepEqual(hexViolations, [], `Stray hardcoded hex colors:\n${hexViolations.join("\n")}`);
  assert.deepEqual(smallFontViolations, [], `Sub-22rpx text drift:\n${smallFontViolations.join("\n")}`);
  assert.deepEqual(smallTouchViolations, [], `Touch targets under 88rpx:\n${smallTouchViolations.join("\n")}`);
  assert.deepEqual(layoutShiftViolations, [], `Disallowed transform/100vw rules:\n${layoutShiftViolations.join("\n")}`);
});

test("all components enable apply-shared styleIsolation and all overlays route exclusively through overlay-sheet with safe-area & capsule clearance", () => {
  const componentJsonFiles = walkFiles(path.join(MINIPROGRAM_ROOT, "components"), [".json"]);
  for (const file of componentJsonFiles) {
    const parsed = JSON.parse(fs.readFileSync(file, "utf8"));
    if (parsed.component) {
      assert.equal(
        parsed.styleIsolation,
        "apply-shared",
        `${relativeToMiniprogram(file)} must declare styleIsolation: "apply-shared"`
      );
    }
  }

  // Canonical z-index tokens live in app.wxss and guarantee overlays stay above app-header/role-tabbar (100)
  const appWxss = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "app.wxss"), "utf8");
  const zTokens = {};
  for (const m of appWxss.matchAll(/(--z-[a-z-]+):\s*(\d+);/g)) {
    zTokens[m[1]] = Number(m[2]);
  }
  assert.ok(zTokens["--z-sheet"] >= 300, "--z-sheet must clear header/tabbar (100)");
  assert.ok(zTokens["--z-modal"] > zTokens["--z-sheet"], "--z-modal must stack above --z-sheet");
  assert.ok(zTokens["--z-drawer-top"] > zTokens["--z-modal"], "--z-drawer-top must stack above --z-modal");

  // Only app-header and role-tabbar may declare position: fixed; overlay-sheet delegates to TDesign t-popup
  const allowedFixedFiles = new Set([
    "components/app-header/index.wxss",
    "components/role-tabbar/index.wxss"
  ]);
  const fixedOverlayFiles = walkMiniprogramFiles([".wxss"])
    .filter((file) => /position:\s*fixed/.test(fs.readFileSync(file, "utf8")))
    .map((file) => relativeToMiniprogram(file));

  const unauthorizedFixed = fixedOverlayFiles.filter((rel) => !allowedFixedFiles.has(rel));
  assert.deepEqual(
    unauthorizedFixed,
    [],
    `Hand-rolled position: fixed overlays are disallowed; use <overlay-sheet> instead:\n${unauthorizedFixed.join("\n")}`
  );

  // Only overlay-sheet may import t-popup directly (adapter facade rule across all 17 callers)
  const directPopupImporters = [];
  for (const file of walkMiniprogramFiles([".json"])) {
    const rel = relativeToMiniprogram(file);
    const parsed = JSON.parse(fs.readFileSync(file, "utf8"));
    const using = parsed.usingComponents || {};
    const importsPopup = Object.entries(using).some(
      ([name, target]) => name === "t-popup" || (typeof target === "string" && target.includes("tdesign-miniprogram/popup/"))
    );
    if (rel === "components/overlay-sheet/index.json") {
      assert.equal(
        using["t-popup"],
        "tdesign-miniprogram/popup/popup",
        "overlay-sheet must declare t-popup from tdesign-miniprogram/popup/popup"
      );
    } else if (importsPopup) {
      directPopupImporters.push(rel);
    }
  }
  assert.deepEqual(
    directPopupImporters,
    [],
    `Pages and components must not import t-popup directly; use <overlay-sheet> instead:\n${directPopupImporters.join("\n")}`
  );

  // Verify overlay-sheet delegates to t-popup with scroll-lock, canonical tier mapping, and dual slots
  const sheetDir = path.join(MINIPROGRAM_ROOT, "components", "overlay-sheet");
  const sheetWxml = fs.readFileSync(path.join(sheetDir, "index.wxml"), "utf8");
  const sheetTs = fs.readFileSync(path.join(sheetDir, "index.ts"), "utf8");
  const sheetWxss = fs.readFileSync(path.join(sheetDir, "index.wxss"), "utf8");

  assert.match(sheetWxml, /<t-popup\b/, "overlay-sheet must delegate overlay rendering to <t-popup>");
  assert.match(sheetWxml, /prevent-scroll-through="\{\{true\}\}"/, "overlay-sheet must enable t-popup scroll lock");
  assert.match(sheetWxml, /close-btn="\{\{false\}\}"/, "overlay-sheet must keep its own local SVG 88rpx close button");
  assert.match(sheetWxml, /z-index="\{\{popupZIndex\}\}"/, "overlay-sheet must forward mapped z-index to t-popup");
  assert.match(sheetWxml, /bind:visible-change="onPopupVisibleChange"/, "overlay-sheet must bridge t-popup visible-change");
  assert.match(sheetWxml, /os-handle-bar/, "overlay-sheet must keep top centered handle bar");
  assert.match(sheetWxml, /os-close-btn/, "overlay-sheet must keep 88x88rpx close button");
  assert.match(sheetWxml, /<slot\s*\/>/, "overlay-sheet must preserve default content slot");
  assert.match(sheetWxml, /<slot\s+name="footer"\s*\/>/, "overlay-sheet must preserve named footer slot");
  assert.doesNotMatch(sheetWxml, /os-backdrop/, "overlay-sheet must remove hand-rolled os-backdrop wrapper");

  assert.match(sheetTs, new RegExp(`sheet:\\s*${zTokens["--z-sheet"]}`), "overlay-sheet sheet tier must match --z-sheet");
  assert.match(sheetTs, new RegExp(`modal:\\s*${zTokens["--z-modal"]}`), "overlay-sheet modal tier must match --z-modal");
  assert.match(sheetTs, new RegExp(`top:\\s*${zTokens["--z-drawer-top"]}`), "overlay-sheet top tier must match --z-drawer-top");
  assert.match(sheetTs, /overlayProps/, "overlay-sheet must pass overlayProps to place backdrop strictly below popup");
  assert.match(sheetTs, /onPopupVisibleChange/, "overlay-sheet must handle t-popup visible-change");

  assert.ok(sheetWxss.includes("safe-area-inset-bottom"), "overlay-sheet must apply env(safe-area-inset-bottom)");
  assert.ok(sheetWxss.includes("safe-area-inset-top"), "overlay-sheet dialog mode must clear top safe-area/capsule");
  assert.match(sheetWxss, /\.os-popup-sheet\s*\{[^}]*padding-bottom:\s*0;/s, "overlay-sheet must clear t-popup--bottom duplicate safe-area padding");
  assert.match(sheetWxss, /\.os-close-btn\s*\{[^}]*width:\s*88rpx;[^}]*height:\s*88rpx;/s);
  for (const match of sheetWxss.matchAll(/max-height:\s*(\d+)vh/g)) {
    assert.ok(
      Number(match[1]) <= 84,
      `overlay-sheet max-height ${match[1]}vh exceeds 84vh WeChat capsule clearance cap`
    );
  }

  // WeChat <block> is non-rendering and cannot project into named slots (such as slot="footer")
  const badBlockSlots = [];
  for (const file of walkMiniprogramFiles([".wxml"])) {
    const content = fs.readFileSync(file, "utf8");
    if (/<block\b[^>]*\bslot=/.test(content)) {
      badBlockSlots.push(relativeToMiniprogram(file));
    }
  }
  assert.deepEqual(
    badBlockSlots,
    [],
    `WeChat <block> cannot carry named slot= attributes; use <view slot="..."> instead:\n${badBlockSlots.join("\n")}`
  );
});

test("zero emojis, zero stale off-token hexes, and zero throwaway prototype or Variant B/C residuals in production tree", () => {
  const uiFiles = [
    ...walkMiniprogramFiles([".wxml", ".ts"]),
    ...walkFiles(path.join(MINIPROGRAM_ROOT, "utils"), [".ts"])
  ];

  const emojiRe = /[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]/u;
  const leakRe = /Ticket\s*\d|工单\s*\d|Variant\s+[BC]|prototypes\/miniprogram-ui/i;
  const staleHexRe = /#5F746A|#D8F3E9/i;

  const emojiHits = [];
  const leakHits = [];
  const staleHexHits = [];

  for (const file of uiFiles) {
    const rel = relativeToMiniprogram(file);
    const lines = fs.readFileSync(file, "utf8").split("\n");
    lines.forEach((line, idx) => {
      if (emojiRe.test(line)) {
        emojiHits.push(`${rel}:${idx + 1}: ${line.trim()}`);
      }
      if (leakRe.test(line)) {
        leakHits.push(`${rel}:${idx + 1}: ${line.trim()}`);
      }
      if (staleHexRe.test(line)) {
        staleHexHits.push(`${rel}:${idx + 1}: ${line.trim()}`);
      }
    });
  }

  assert.deepEqual(emojiHits, [], `Emojis found in UI chrome:\n${emojiHits.join("\n")}`);
  assert.deepEqual(leakHits, [], `Prototype/ticket leaks found:\n${leakHits.join("\n")}`);
  assert.deepEqual(staleHexHits, [], `Stale off-token hexes found:\n${staleHexHits.join("\n")}`);

  // Confirm throwaway static prototype directory has been archived off the production branch
  assert.equal(
    fs.existsSync(path.join(REPO_ROOT, "prototypes", "miniprogram-ui")),
    false,
    "prototypes/miniprogram-ui must be archived to branch prototype/miniprogram-ui and removed from main"
  );

  // Verify expanded 1.8 stroke-width linear SVG icon set (ADR-0010)
  const iconsTs = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "utils", "icons.ts"), "utf8");
  assert.match(iconsTs, /stroke-width="1\.8"/);
  for (const iconName of [
    "moreHorizontal",
    "chevronDown",
    "sliders",
    "edit",
    "trash",
    "ticket",
    "star",
    "checkCircle"
  ]) {
    assert.match(iconsTs, new RegExp(`\\b${iconName}:`), `Missing ADR-0010 SVG icon: ${iconName}`);
  }
});

test("Variant A 4-Tab ceiling, zero minor login or free AI chat window, and default-folded parent guide card hold", () => {
  // 1) Server WorkspaceNavigation & role-tabbar strictly enforce 4-Tab ceiling (0 tabs for guest)
  const navPath = path.join(REPO_ROOT, "server", "app", "services", "identity", "workspace_navigation.rb");
  const navContent = fs.readFileSync(navPath, "utf8");
  const tabBlocks = [...navContent.matchAll(/tabs:\s*\[([\s\S]*?)\]/g)];
  assert.equal(tabBlocks.length, 4, "Expected exactly 4 role navigation definitions");

  for (const [idx, match] of tabBlocks.entries()) {
    const tabEntries = [...match[1].matchAll(/\{\s*key:\s*"([^"]+)",\s*label:\s*"([^"]+)"/g)];
    if (idx < 3) {
      assert.equal(tabEntries.length, 4, `Non-guest role #${idx + 1} must maintain strict 4-Tab structure`);
    } else {
      assert.equal(tabEntries.length, 0, "Guest perspective must render zero bottom tabs");
    }
    for (const [, key, label] of tabEntries) {
      assert.doesNotMatch(
        `${key} ${label}`,
        /刷题|自由问答|自由聊天|AI聊天|AI对话|学员登录|flashcard|chat_window/i,
        `Forbidden 5th drill/chat/student-login tab detected: ${key} (${label})`
      );
    }
  }

  // 2) Production Mini Program files never introduce standalone student login or free multi-turn minor AI chat UI
  const uiFiles = [
    ...walkMiniprogramFiles([".wxml", ".ts"]),
    ...walkFiles(path.join(MINIPROGRAM_ROOT, "utils"), [".ts"])
  ];
  const forbiddenUiHits = [];
  const forbiddenRe = /学员独立登录|学生账号登录|自由多轮.*聊天|AI聊天窗|free_ai_chat|student_login/i;
  for (const file of uiFiles) {
    const rel = relativeToMiniprogram(file);
    const lines = fs.readFileSync(file, "utf8").split("\n");
    lines.forEach((line, idx) => {
      if (forbiddenRe.test(line)) {
        forbiddenUiHits.push(`${rel}:${idx + 1}: ${line.trim()}`);
      }
    });
  }
  assert.deepEqual(forbiddenUiHits, [], `Forbidden student login or minor chat UI found:\n${forbiddenUiHits.join("\n")}`);

  // 3) Parent Guide Card component enforces 3 separated Socratic steps, default-folded double-tap answer, and zero chat inputs
  const pgcDir = path.join(MINIPROGRAM_ROOT, "components", "parent-guide-card");
  const pgcTs = fs.readFileSync(path.join(pgcDir, "index.ts"), "utf8");
  const pgcWxml = fs.readFileSync(path.join(pgcDir, "index.wxml"), "utf8");
  const pmWxml = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "components", "parent-mistakes-panel", "index.wxml"), "utf8");

  assert.match(pgcTs, /answerRevealStep:\s*0/, "Parent guide card must default to folded step 0");
  assert.match(pgcWxml, /card\.step1_focus/);
  assert.match(pgcWxml, /card\.step2_hint/);
  assert.match(pgcWxml, /card\.step3_mini_check/);
  assert.match(pgcWxml, /answerRevealStep === 2[\s\S]*card\.folded_answer/);
  assert.doesNotMatch(pgcWxml, /<(?:input|textarea)\b/i, "Parent guide card must stay read-only with zero chat inputs");
  assert.match(pmWxml, /<parent-guide-card\b/);
});

test("TDesign Miniprogram foundation pins dependency, removes style: v2, keeps non-v2 resets, and maps core --td-* tokens (ADR-0011)", () => {
  const pkgJson = JSON.parse(fs.readFileSync(path.join(MINIPROGRAM_ROOT, "package.json"), "utf8"));
  const tdesignVersion = pkgJson.dependencies?.["tdesign-miniprogram"];
  assert.equal(typeof tdesignVersion, "string", "miniprogram/package.json must declare tdesign-miniprogram in dependencies");
  assert.match(tdesignVersion, /^\d+\.\d+\.\d+/, `tdesign-miniprogram version must be pinned, got: ${tdesignVersion}`);

  const projectConfig = JSON.parse(fs.readFileSync(path.join(MINIPROGRAM_ROOT, "project.config.json"), "utf8"));
  assert.equal(projectConfig.setting?.packNpmManually, false, "Keep standard WeChat DevTools npm build (packNpmManually: false)");

  const gitignore = fs.readFileSync(path.join(REPO_ROOT, ".gitignore"), "utf8");
  assert.match(gitignore, /^miniprogram\/miniprogram_npm\/?$/m, ".gitignore must exclude miniprogram/miniprogram_npm/");

  const appJson = JSON.parse(fs.readFileSync(path.join(MINIPROGRAM_ROOT, "app.json"), "utf8"));
  assert.notEqual(appJson.style, "v2", 'miniprogram/app.json must omit "style": "v2" for TDesign compatibility');

  const appWxss = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "app.wxss"), "utf8");
  assert.doesNotMatch(
    appWxss,
    /@import\s+['"][^'"]*tdesign-miniprogram[^'"]*theme\/(?:_index|_dark)\.wxss['"]/,
    "Do not import TDesign default/dark theme stylesheet; keep Warm Stationery single light theme"
  );

  const requiredTdTokens = [
    "--td-brand-color",
    "--td-brand-color-active",
    "--td-brand-color-light",
    "--td-warning-color",
    "--td-error-color",
    "--td-success-color",
    "--td-bg-color-page",
    "--td-bg-color-container",
    "--td-bg-color-secondarycontainer",
    "--td-text-color-primary",
    "--td-text-color-secondary",
    "--td-text-color-placeholder",
    "--td-text-color-anti",
    "--td-border-level-1-color",
    "--td-component-stroke",
    "--td-radius-default",
    "--td-radius-large",
    "--td-radius-extra",
    "--td-radius-extraLarge",
    "--td-toast-bg-color",
    "--td-overlay-bg-color",
    "--td-skeleton-bg-color",
    "--td-loading-color",
    "--td-image-loading-bg-color"
  ];
  for (const token of requiredTdTokens) {
    assert.match(appWxss, new RegExp(`${token}:\\s*[^;]+;`), `Missing required TDesign theme token in app.wxss: ${token}`);
  }

  // Non-v2 baseline resets must stay intact without polluting TDesign internal t-button
  assert.match(appWxss, /button\.btn::after\s*\{[^}]*border:\s*none;/s, "app.wxss must clear legacy non-v2 button::after border");
  assert.match(
    appWxss,
    /button\.btn\[disabled\]\[type=['"]default['"]\]/,
    "app.wxss must preserve disabled styles for legacy non-v2 default buttons"
  );
  assert.match(appWxss, /\binput\s*\{[^}]*height:\s*88rpx;/s, "app.wxss must normalize legacy non-v2 native input height");
  assert.match(appWxss, /\btextarea\s*\{[^}]*width:\s*100%;/s, "app.wxss must normalize legacy non-v2 native textarea width");
});

test("unified feedback gateway and TDesign feedback mounts are wired across all 4 pages above top overlay tier", () => {
  const appWxss = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "app.wxss"), "utf8");
  const topTierMatch = appWxss.match(/--z-drawer-top:\s*(\d+);/);
  assert.ok(topTierMatch, "Missing --z-drawer-top token in app.wxss");
  const topTierZ = Number(topTierMatch[1]);

  const feedbackPath = path.join(MINIPROGRAM_ROOT, "utils", "feedback.ts");
  assert.equal(fs.existsSync(feedbackPath), true, "Missing unified feedback gateway at utils/feedback.ts");
  const feedbackTs = fs.readFileSync(feedbackPath, "utf8");
  for (const symbol of [
    "export const FEEDBACK_SELECTORS",
    "export const FEEDBACK_Z_INDEX",
    "export function createFeedbackGateway",
    "export function showToast",
    "export function queueToast",
    "export function flushPendingToast",
    "export function showMessage",
    "export function showConfirm"
  ]) {
    assert.ok(feedbackTs.includes(symbol), `utils/feedback.ts missing expected export: ${symbol}`);
  }

  for (const key of ["dialog", "toast", "message"]) {
    const match = feedbackTs.match(new RegExp(`${key}:\\s*(\\d+)`));
    assert.ok(match, `utils/feedback.ts missing FEEDBACK_Z_INDEX.${key}`);
    assert.ok(
      Number(match[1]) > topTierZ,
      `FEEDBACK_Z_INDEX.${key} (${match[1]}) must stay strictly above --z-drawer-top (${topTierZ})`
    );
  }

  const expectedMounts = [
    { page: "workspace", components: ["t-toast", "t-message", "t-dialog"], forbidden: [] },
    { page: "login", components: ["t-toast", "t-message"], forbidden: ["t-dialog"] },
    { page: "role-switch", components: ["t-toast", "t-message"], forbidden: ["t-dialog"] },
    { page: "invite-bind", components: ["t-toast", "t-message"], forbidden: ["t-dialog"] }
  ];
  const componentPaths = {
    "t-toast": "tdesign-miniprogram/toast/toast",
    "t-message": "tdesign-miniprogram/message/message",
    "t-dialog": "tdesign-miniprogram/dialog/dialog"
  };

  for (const { page, components, forbidden } of expectedMounts) {
    const jsonPath = path.join(MINIPROGRAM_ROOT, "pages", page, "index.json");
    const wxmlPath = path.join(MINIPROGRAM_ROOT, "pages", page, "index.wxml");
    const parsed = JSON.parse(fs.readFileSync(jsonPath, "utf8"));
    const using = parsed.usingComponents || {};
    const wxml = fs.readFileSync(wxmlPath, "utf8");

    for (const tag of components) {
      assert.equal(using[tag], componentPaths[tag], `pages/${page}/index.json must register ${tag}`);
      assert.match(wxml, new RegExp(`<${tag}\\b[^>]*id="${tag}"`), `pages/${page}/index.wxml must mount <${tag} id="${tag}">`);
    }
    for (const tag of forbidden) {
      assert.equal(using[tag], undefined, `pages/${page}/index.json should not mount unused ${tag}`);
      assert.doesNotMatch(wxml, new RegExp(`<${tag}\\b`), `pages/${page}/index.wxml should not render unused <${tag}>`);
    }
  }

  const pkgJson = JSON.parse(fs.readFileSync(path.join(MINIPROGRAM_ROOT, "package.json"), "utf8"));
  assert.match(pkgJson.scripts?.["test:utils"] || "", /tests\/feedback\.test\.mjs/, "package.json test:utils must run tests/feedback.test.mjs");

  // Disallow bare wx.showToast / wx.hideToast / wx.showModal outside utils/feedback.ts
  const tsRoots = ["pages", "components", "adapters", "modules", "services", "utils"];
  const productionTsFiles = [
    path.join(MINIPROGRAM_ROOT, "app.ts"),
    ...tsRoots.flatMap((dir) => walkFiles(path.join(MINIPROGRAM_ROOT, dir), [".ts"]))
  ].filter((file) => fs.existsSync(file));

  const bareToastHits = [];
  const bareModalHits = [];
  for (const file of productionTsFiles) {
    const rel = relativeToMiniprogram(file);
    if (rel === "utils/feedback.ts") continue;
    const stripped = fs
      .readFileSync(file, "utf8")
      .replace(/\/\*[\s\S]*?\*\//g, (block) => block.replace(/[^\n]/g, ""))
      .replace(/\/\/.*$/gm, "");
    stripped.split("\n").forEach((line, idx) => {
      if (/\bwx\.(?:showToast|hideToast)\b/.test(line)) {
        bareToastHits.push(`${rel}:${idx + 1}: ${line.trim()}`);
      }
      if (/\bwx\.showModal\b/.test(line)) {
        bareModalHits.push(`${rel}:${idx + 1}: ${line.trim()}`);
      }
    });
  }
  assert.deepEqual(
    bareToastHits,
    [],
    `Bare wx.showToast/wx.hideToast calls must route through utils/feedback.ts:\n${bareToastHits.join("\n")}`
  );
  assert.deepEqual(
    bareModalHits,
    [],
    `Bare wx.showModal calls must route through utils/feedback.ts:\n${bareModalHits.join("\n")}`
  );

  // Entry pages must queueToast before wx.reLaunch so t-toast survives outgoing page teardown
  for (const entryPage of ["login", "role-switch", "invite-bind"]) {
    const src = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "pages", entryPage, "index.ts"), "utf8");
    assert.doesNotMatch(
      src,
      /\bshowToast\([\s\S]{0,120}\bwx\.reLaunch\b/,
      `pages/${entryPage}/index.ts must use queueToast() instead of showToast() right before wx.reLaunch`
    );
  }
  const workspaceTs = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "pages", "workspace", "index.ts"), "utf8");
  assert.match(workspaceTs, /\bflushPendingToast\(\)/, "pages/workspace/index.ts must flush queued cross-route toasts");
});

test("t-image is encapsulated exclusively inside media-photo while svg-icon and trial-pass barcode stay native", () => {
  const mediaJsonRel = "components/media-photo/index.json";
  assert.equal(fs.existsSync(path.join(MINIPROGRAM_ROOT, mediaJsonRel)), true, `Missing deep module ${mediaJsonRel}`);

  const directImageImporters = [];
  for (const file of walkMiniprogramFiles([".json"])) {
    const rel = relativeToMiniprogram(file);
    const using = JSON.parse(fs.readFileSync(file, "utf8")).usingComponents || {};
    const importsImage = Object.entries(using).some(
      ([name, target]) => name === "t-image" || (typeof target === "string" && target.includes("tdesign-miniprogram/image/"))
    );
    if (rel === mediaJsonRel) {
      assert.equal(using["t-image"], "tdesign-miniprogram/image/image", `${mediaJsonRel} must register t-image`);
      assert.equal(using["svg-icon"], "../svg-icon/index", `${mediaJsonRel} must register local svg-icon for error fallback`);
    } else if (importsImage) {
      directImageImporters.push(rel);
    }
  }
  assert.deepEqual(
    directImageImporters,
    [],
    `Pages and modules must not import t-image directly; use <media-photo> instead:\n${directImageImporters.join("\n")}`
  );

  const allowedNativeImages = new Set([
    "components/svg-icon/index.wxml",
    "components/guest-trial-pass-card/index.wxml"
  ]);
  const nativeImageFiles = [];
  for (const file of walkMiniprogramFiles([".wxml"])) {
    const rel = relativeToMiniprogram(file);
    if (/<image\b/.test(fs.readFileSync(file, "utf8"))) {
      nativeImageFiles.push(rel);
    }
  }
  assert.deepEqual(
    nativeImageFiles.filter((rel) => !allowedNativeImages.has(rel)),
    [],
    `Bare <image> tags outside svg-icon and trial-pass barcode must use <media-photo>:\n${nativeImageFiles.join("\n")}`
  );
  for (const required of allowedNativeImages) {
    assert.ok(nativeImageFiles.includes(required), `${required} must keep its native <image> tag`);
  }

  const mediaWxml = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "components", "media-photo", "index.wxml"), "utf8");
  assert.match(mediaWxml, /<t-image\b/, "media-photo must wrap <t-image>");
  assert.match(mediaWxml, /lazy="\{\{true\}\}"/, "media-photo must enable lazy loading");
  assert.match(mediaWxml, /error="slot"/, "media-photo must override default CDN icon error fallback");
  assert.match(mediaWxml, /<view\b[^>]*slot="error"/, "media-photo must use <view slot=\"error\">");
  assert.match(mediaWxml, /<svg-icon\b/, "media-photo error slot must render local svg-icon");

  const appWxss = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "app.wxss"), "utf8");
  assert.doesNotMatch(appWxss, /\.media-img-(?:frame|error)\b/, "media-photo styles should stay local to components/media-photo/index.wxss");
});

test("t-skeleton and t-loading are encapsulated exclusively inside loading-skeleton with private presets", () => {
  const skeletonJsonRel = "components/loading-skeleton/index.json";
  assert.equal(fs.existsSync(path.join(MINIPROGRAM_ROOT, skeletonJsonRel)), true, `Missing deep module ${skeletonJsonRel}`);

  const directSkeletonImporters = [];
  for (const file of walkMiniprogramFiles([".json"])) {
    const rel = relativeToMiniprogram(file);
    const using = JSON.parse(fs.readFileSync(file, "utf8")).usingComponents || {};
    const importsSkeletonOrLoading = Object.entries(using).some(
      ([name, target]) =>
        name === "t-skeleton" ||
        name === "t-loading" ||
        (typeof target === "string" &&
          (target.includes("tdesign-miniprogram/skeleton/") || target.includes("tdesign-miniprogram/loading/")))
    );
    if (rel === skeletonJsonRel) {
      assert.equal(using["t-skeleton"], "tdesign-miniprogram/skeleton/skeleton", `${skeletonJsonRel} must register t-skeleton`);
      assert.equal(using["t-loading"], "tdesign-miniprogram/loading/loading", `${skeletonJsonRel} must register t-loading`);
    } else if (importsSkeletonOrLoading) {
      directSkeletonImporters.push(rel);
    }
  }
  assert.deepEqual(
    directSkeletonImporters,
    [],
    `Pages and modules must not import t-skeleton/t-loading directly; use <loading-skeleton> instead:\n${directSkeletonImporters.join("\n")}`
  );

  const skeletonWxml = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "components", "loading-skeleton", "index.wxml"), "utf8");
  assert.match(skeletonWxml, /<t-skeleton\b/, "loading-skeleton must wrap <t-skeleton>");
  assert.match(skeletonWxml, /animation="gradient"/, "loading-skeleton must use gradient shimmer animation");
  assert.match(skeletonWxml, /<t-loading\b/, "loading-skeleton must wrap <t-loading>");
  assert.match(skeletonWxml, /theme="circular"/, "loading-skeleton must use pure-CSS circular indicator");

  assert.equal(
    fs.existsSync(path.join(MINIPROGRAM_ROOT, "utils", "skeleton.ts")),
    false,
    "utils/skeleton.ts presets must stay private inside components/loading-skeleton/index.ts"
  );

  const strayTsImports = walkMiniprogramFiles([".ts"])
    .filter((file) => /utils\/skeleton/.test(fs.readFileSync(file, "utf8")))
    .map(relativeToMiniprogram);
  assert.deepEqual(strayTsImports, [], `Callers must not import utils/skeleton:\n${strayTsImports.join("\n")}`);

  const strayWxmlWrappers = walkMiniprogramFiles([".wxml"])
    .filter((file) => /\bskeleton-(?:stack|card|block|loading-row)\b/.test(fs.readFileSync(file, "utf8")))
    .map(relativeToMiniprogram);
  assert.deepEqual(strayWxmlWrappers, [], `Callers must not hand-roll skeleton wrappers:\n${strayWxmlWrappers.join("\n")}`);

  const appWxss = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "app.wxss"), "utf8");
  assert.doesNotMatch(
    appWxss,
    /\.skeleton-(?:stack|card|block|loading-row)\b/,
    "loading-skeleton styles should stay local to components/loading-skeleton/index.wxss"
  );
});

test("login page dev quick-switch drawer and custom phone login are strictly gated behind enableDevMockLogin", () => {
  const envTs = fs.readFileSync(path.join(MINIPROGRAM_ROOT, "config", "env.ts"), "utf8");
  assert.match(envTs, /envVersion === "develop"/, "enableDevMockLogin must be gated strictly to develop builds");
  assert.match(envTs, /enableDevMockLogin:\s*detectIsDevelopBuild\(\)/);

  const loginDir = path.join(MINIPROGRAM_ROOT, "pages", "login");
  const loginWxml = fs.readFileSync(path.join(loginDir, "index.wxml"), "utf8");
  const loginTs = fs.readFileSync(path.join(loginDir, "index.ts"), "utf8");
  const loginWxss = fs.readFileSync(path.join(loginDir, "index.wxss"), "utf8");

  const openMatch = loginWxml.match(
    /<view\b[^>]*wx:if="\{\{enableDevMockLogin\}\}"[^>]*class="[^"]*\bdev-collapse\b[^"]*"[^>]*>/
  );
  assert.ok(openMatch, "pages/login/index.wxml must wrap .dev-collapse inside wx:if=\"{{enableDevMockLogin}}\"");

  // 平衡扫描 <view> / </view>，确保全部开发联调控件严格位于门禁容器内部
  const startIdx = openMatch.index;
  const tagRe = /<\/?view\b[^>]*\/?>/g;
  tagRe.lastIndex = startIdx;
  let depth = 0;
  let endIdx = -1;
  let tagMatch;
  while ((tagMatch = tagRe.exec(loginWxml)) !== null) {
    const token = tagMatch[0];
    if (token.startsWith("</view")) {
      depth -= 1;
      if (depth === 0) {
        endIdx = tagRe.lastIndex;
        break;
      }
    } else if (!token.endsWith("/>")) {
      depth += 1;
    }
  }
  assert.ok(endIdx > startIdx, "Failed to locate matching closing </view> for gated .dev-collapse drawer");

  const gatedWxml = loginWxml.slice(startIdx, endIdx);
  const outsideWxml = loginWxml.slice(0, startIdx) + loginWxml.slice(endIdx);

  const expectedPhones = [
    "13800000001",
    "13800000002",
    "13800000003",
    "13800000004",
    "13800000005",
    "13900008801",
    "13900009999"
  ];
  for (const phone of expectedPhones) {
    assert.ok(gatedWxml.includes(`data-phone="${phone}"`), `Missing gated quick-switch phone ${phone}`);
    assert.equal(outsideWxml.includes(phone), false, `Dev phone ${phone} leaked outside enableDevMockLogin gate`);
  }
  assert.match(gatedWxml, /data-phone="13900009999"[\s\S]*?干净未报名/, "13900009999 must be clearly labeled as clean unregistered guest");

  for (const marker of ["onDevMockLogin", "onDevCustomPhoneInput", "onDevCustomPhoneLogin", "dev-custom-input", "dev-custom-btn", "dev-account-row"]) {
    assert.ok(gatedWxml.includes(marker), `Expected ${marker} inside enableDevMockLogin gate`);
    assert.equal(outsideWxml.includes(marker), false, `${marker} leaked outside enableDevMockLogin gate`);
  }
  assert.equal(outsideWxml.includes("mock_phone"), false, "mock_phone marker leaked outside enableDevMockLogin gate");

  assert.match(loginTs, /enableDevMockLogin:\s*ENV_CONFIG\.enableDevMockLogin/);
  assert.match(loginTs, /devDrawerExpanded:\s*false/);
  assert.match(loginTs, /\/\^1\\d\{10\}\$\//, "Custom dev phone login must validate 1-prefixed 11-digit mainland phone");
  for (const handler of ["onToggleDevDrawer", "onDevMockLogin", "onDevCustomPhoneLogin"]) {
    assert.match(
      loginTs,
      new RegExp(`${handler}\\([^)]*\\)\\s*\\{[\\s\\S]{0,120}!this\\.data\\.enableDevMockLogin`),
      `${handler} must guard against invocation when enableDevMockLogin is false`
    );
  }

  assert.match(loginWxss, /\.dev-custom-input\s*\{[^}]*height:\s*88rpx;[^}]*line-height:\s*88rpx;/s);
  assert.match(loginWxss, /\.dev-custom-btn\s*\{[^}]*min-height:\s*88rpx;/s);
});
