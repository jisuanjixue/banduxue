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
const outDir = fs.mkdtempSync(path.join(os.tmpdir(), "banduxue-poster-barcode-test-"));

// Compile poster-canvas.ts and barcode.ts into a fresh OS temp directory (zero extra deps)
const tscBin = path.join(projectRoot, "node_modules", ".bin", "tsc");
execFileSync(
  tscBin,
  [
    path.join(projectRoot, "utils", "poster-canvas.ts"),
    path.join(projectRoot, "utils", "barcode.ts"),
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
const { drawPrivacyProgressPoster, POSTER_WIDTH, POSTER_HEIGHT } = require(
  path.join(outDir, "utils", "poster-canvas.js")
);
const { buildCode39SvgDataUri } = require(path.join(outDir, "utils", "barcode.js"));

test.after(() => {
  fs.rmSync(outDir, { recursive: true, force: true });
});

function createFakeCanvas(imageBehaviors = {}) {
  const ops = [];
  const ctx = {
    fillStyle: "",
    strokeStyle: "",
    lineWidth: 1,
    font: "",
    save() {
      ops.push({ type: "save" });
    },
    restore() {
      ops.push({ type: "restore" });
    },
    scale(x, y) {
      ops.push({ type: "scale", x, y });
    },
    fillRect(x, y, w, h) {
      ops.push({ type: "fillRect", x, y, w, h, fillStyle: ctx.fillStyle });
    },
    strokeRect(x, y, w, h) {
      ops.push({ type: "strokeRect", x, y, w, h });
    },
    beginPath() {
      ops.push({ type: "beginPath" });
    },
    moveTo(x, y) {
      ops.push({ type: "moveTo", x, y });
    },
    lineTo(x, y) {
      ops.push({ type: "lineTo", x, y });
    },
    arc(x, y, r, startAngle, endAngle) {
      ops.push({ type: "arc", x, y, r, startAngle, endAngle });
    },
    fill() {
      ops.push({ type: "fill" });
    },
    stroke() {
      ops.push({ type: "stroke" });
    },
    fillText(text, x, y) {
      ops.push({ type: "fillText", text, x, y, font: ctx.font, fillStyle: ctx.fillStyle });
    },
    measureText(text) {
      // Deterministic 18px per char width approximation for wrapping assertions
      return { width: String(text).length * 18 };
    },
    drawImage(image, sx, sy, sw, sh, dx, dy, dw, dh) {
      ops.push({ type: "drawImage", src: image?.src, sx, sy, sw, sh, dx, dy, dw, dh });
    }
  };

  const canvas = {
    width: 0,
    height: 0,
    ops,
    getContext() {
      return ctx;
    },
    createImage() {
      const img = {
        _src: "",
        width: 0,
        height: 0,
        onload: null,
        onerror: null,
        get src() {
          return this._src;
        },
        set src(value) {
          this._src = value;
          const behavior = imageBehaviors[value] || { status: "error" };
          queueMicrotask(() => {
            if (behavior.status === "load") {
              this.width = behavior.width;
              this.height = behavior.height;
              if (this.onload) {
                this.onload();
              }
            } else if (behavior.status === "error") {
              if (this.onerror) {
                this.onerror(new Error("failed"));
              }
            }
            // status === "hang" intentionally never fires callbacks to test timeout fallback
          });
        }
      };
      return img;
    }
  };

  return canvas;
}

function buildPosterFixture(overrides = {}) {
  return {
    privacy_protected: true,
    privacy_badge_text: "隐私脱敏已开启",
    theme: "growth_report",
    theme_label: "成长与字迹对比卡",
    student_nickname: "乐乐",
    grade: 3,
    grade_label: "3年级",
    referrer_display_name: "乐乐妈妈",
    headline: "乐乐 同学阶段成长见证",
    highlight_tagline: "高效专注 + 错题巩固 + 工整书写",
    metrics: [
      { label: "作业效率提速", value: "12", unit: "分钟" },
      { label: "攻克错题数", value: "8", unit: "道" },
      { label: "累计习惯积分", value: "160", unit: "分" }
    ],
    unlocked_badges: [
      { student_badge_id: 1, name: "专注小能手", icon_key: "focus", unlocked_on: "2026-12-01" }
    ],
    handwriting_comparison: {
      available: true,
      early: {
        media_asset_id: 10,
        signed_url: "https://example.test/early.png",
        storage_public: false,
        report_date: "2026-11-01"
      },
      latest: {
        media_asset_id: 11,
        signed_url: "https://example.test/latest.png",
        storage_public: false,
        report_date: "2026-12-01"
      }
    },
    teacher_excerpt: "乐乐近期坚持按时完成作业并认真订正错题，书写愈发工整稳定。",
    qrcode: {
      scene: "rp5s9c2",
      page: "pages/workspace/index",
      referral_code: "rp5s9c2",
      content_type: "image/png",
      data_uri: "data:image/png;base64,REAL_QR",
      media_asset: null,
      caption_title: "长按扫码 · 免费测一测孩子错题薄弱点",
      caption_subtitle: "赠好朋友线下《试托体验卡》（乐乐妈妈推荐）"
    },
    share_card: {
      referral_code: "rp5s9c2",
      share_title: "乐乐妈妈晒出进步海报",
      share_subtitle: "隐私脱敏分享",
      share_path: "/pages/workspace/index?scene=rp5s9c2",
      button_text: "转发给微信好友",
      dev_preview_path: "/pages/workspace/index?scene=rp5s9c2"
    },
    ...overrides
  };
}

test("drawPrivacyProgressPoster scales 2:3 integer canvas via injectable pixelRatio and renders handwriting + QR images", async () => {
  const canvas = createFakeCanvas({
    "https://example.test/early.png": { status: "load", width: 400, height: 200 },
    "https://example.test/latest.png": { status: "load", width: 300, height: 300 },
    "data:image/png;base64,REAL_QR": { status: "load", width: 280, height: 280 }
  });

  // High pixelRatio (3.4) clamps to 2 for crisp integer 2:3 output without global `wx`
  await drawPrivacyProgressPoster(canvas, buildPosterFixture(), { pixelRatio: 3.4 });

  assert.equal(canvas.width, POSTER_WIDTH * 2);
  assert.equal(canvas.height, POSTER_HEIGHT * 2);
  assert.equal(canvas.ops[0].type, "save");
  assert.deepEqual(canvas.ops[1], { type: "scale", x: 2, y: 2 });
  assert.equal(canvas.ops[canvas.ops.length - 1].type, "restore");

  const drawImages = canvas.ops.filter((op) => op.type === "drawImage");
  assert.equal(drawImages.length, 3);
  // Early & latest handwriting images drawn into left (x=48) and right (x=296) slots with cover crop
  assert.equal(drawImages[0].dx, 48);
  assert.equal(drawImages[0].dy, 502);
  assert.equal(drawImages[0].dw, 216);
  assert.equal(drawImages[0].dh, 124);
  assert.equal(drawImages[1].dx, 296);
  // Real QR image drawn at bottom-right (404, 680, 112, 112)
  assert.equal(drawImages[2].sx, 404);
  assert.equal(drawImages[2].sy, 680);
  assert.equal(drawImages[2].sw, 112);
  assert.equal(drawImages[2].sh, 112);

  // Privacy subtitle and scene code rendered cleanly
  const texts = canvas.ops.filter((op) => op.type === "fillText").map((op) => op.text);
  assert.ok(texts.some((t) => t.includes("3年级 · 隐私脱敏保护中")));
  assert.ok(texts.some((t) => t === "专属推荐码：rp5s9c2"));
});

test("drawPrivacyProgressPoster falls back to Tianzige grid and vector QR badge on 1x1 or hung images", async () => {
  const canvas = createFakeCanvas({
    "https://example.test/early.png": { status: "error" },
    "https://example.test/latest.png": { status: "hang" },
    "data:image/png;base64,REAL_QR": { status: "load", width: 1, height: 1 }
  });

  await drawPrivacyProgressPoster(canvas, buildPosterFixture(), {
    pixelRatio: 1,
    imageTimeoutMs: 20
  });

  assert.equal(canvas.width, POSTER_WIDTH);
  assert.equal(canvas.height, POSTER_HEIGHT);
  assert.equal(canvas.ops.filter((op) => op.type === "drawImage").length, 0);

  const texts = canvas.ops.filter((op) => op.type === "fillText").map((op) => op.text);
  assert.ok(texts.includes("入托初期字迹样本"));
  assert.ok(texts.includes("最新工整字迹样本"));

  // Vector fallback QR ring uses two concentric arcs at (460, 736)
  const arcs = canvas.ops.filter((op) => op.type === "arc");
  assert.equal(arcs.length, 2);
  assert.equal(arcs[0].x, 460);
  assert.equal(arcs[0].y, 736);
});

test("drawPrivacyProgressPoster wraps long teacher excerpt up to 3 lines when handwriting comparison is unavailable", async () => {
  const canvas = createFakeCanvas({
    "data:image/png;base64,REAL_QR": { status: "load", width: 280, height: 280 }
  });

  const longExcerpt =
    "乐乐近期每天到校都能第一时间拿出校内作业清单逐项勾选，书写工整度明显提升，遇到错题会主动圈画关键条件并举一反三巩固练习，习惯非常稳定。";
  await drawPrivacyProgressPoster(
    canvas,
    buildPosterFixture({
      handwriting_comparison: { available: false, early: null, latest: null },
      teacher_excerpt: longExcerpt
    }),
    { pixelRatio: 2 }
  );

  const excerptDraws = canvas.ops.filter((op) => op.type === "fillText" && op.x === 68);
  assert.equal(excerptDraws.length, 3);
  assert.equal(excerptDraws[0].y, 528);
  assert.equal(excerptDraws[1].y, 564);
  assert.equal(excerptDraws[2].y, 600);
});

test("buildCode39SvgDataUri encodes valid Code 39 bars with start/stop asterisks, sanitizes input, and rejects empty strings", () => {
  assert.equal(buildCode39SvgDataUri(""), "");
  assert.equal(buildCode39SvgDataUri("###***中文"), "");

  const uri = buildCode39SvgDataUri("tp-2026a!", "#146C54");
  assert.ok(uri.startsWith("data:image/svg+xml;charset=utf-8,"));

  const svg = decodeURIComponent(uri.slice("data:image/svg+xml;charset=utf-8,".length));
  assert.ok(svg.startsWith('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 '));
  assert.ok(svg.endsWith("</svg>"));

  // Sanitized payload is "TP-2026A" (8 chars) + 2 start/stop '*' chars = 10 symbols.
  // Each Code 39 symbol emits 5 solid bars (indices 0,2,4,6,8) -> 50 bar rects + 1 white background rect.
  const barRects = svg.match(/fill="#146C54"/g) || [];
  assert.equal(barRects.length, 50);

  // Verify viewBox total width is exact integer:
  // quietZone(12) + 10 chars * (3 wide * 5 + 6 narrow * 2 + 1 inter-char narrow gap * 2 = 29) + quietZone(12) = 314
  const match = svg.match(/viewBox="0 0 (\d+) (\d+)"/);
  assert.ok(match);
  assert.equal(Number(match[1]), 314);
  assert.equal(Number(match[2]), 52);
});
