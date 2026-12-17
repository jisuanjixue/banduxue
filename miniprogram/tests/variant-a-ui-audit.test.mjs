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

  // Only app-header, role-tabbar, and the single overlay-sheet deep module may declare position: fixed
  const allowedFixedFiles = new Set([
    "components/app-header/index.wxss",
    "components/role-tabbar/index.wxss",
    "components/overlay-sheet/index.wxss"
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

  // Verify the single overlay-sheet deep module satisfies 84vh capsule clearance, safe-area padding & 88rpx close target
  const sheetWxss = fs.readFileSync(
    path.join(MINIPROGRAM_ROOT, "components", "overlay-sheet", "index.wxss"),
    "utf8"
  );
  assert.ok(sheetWxss.includes("safe-area-inset-bottom"), "overlay-sheet must apply env(safe-area-inset-bottom)");
  assert.ok(sheetWxss.includes("safe-area-inset-top"), "overlay-sheet dialog mode must clear top safe-area/capsule");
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
