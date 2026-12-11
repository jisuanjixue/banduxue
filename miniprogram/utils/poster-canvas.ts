import { ProgressPosterPayload } from "../types/acquisition";

// Fixed 2:3 vertical Canvas coordinate space (strictly integer coordinates).
export const POSTER_WIDTH = 560;
export const POSTER_HEIGHT = 840;

export interface CanvasImageLike {
  src: string;
  width: number;
  height: number;
  onload: (() => void) | null;
  onerror: ((err?: unknown) => void) | null;
}

export interface PosterCanvas2DContext {
  fillStyle: string;
  strokeStyle: string;
  lineWidth: number;
  font: string;
  save(): void;
  restore(): void;
  scale(x: number, y: number): void;
  fillRect(x: number, y: number, w: number, h: number): void;
  strokeRect(x: number, y: number, w: number, h: number): void;
  beginPath(): void;
  moveTo(x: number, y: number): void;
  lineTo(x: number, y: number): void;
  arc(x: number, y: number, r: number, startAngle: number, endAngle: number): void;
  fill(): void;
  stroke(): void;
  fillText(text: string, x: number, y: number): void;
  measureText(text: string): { width: number };
  drawImage(
    image: unknown,
    sx: number,
    sy: number,
    sw?: number,
    sh?: number,
    dx?: number,
    dy?: number,
    dw?: number,
    dh?: number
  ): void;
}

export interface Canvas2DNode {
  width: number;
  height: number;
  createImage(): CanvasImageLike;
  getContext(type: "2d"): PosterCanvas2DContext;
}

export interface PosterRenderOptions {
  // Optional injectable DPR so headless Node tests run without a global `wx` runtime.
  pixelRatio?: number;
  // Optional image load timeout (ms) for deterministic fallback testing.
  imageTimeoutMs?: number;
}

function resolvePixelRatio(injected?: number): number {
  if (typeof injected === "number" && Number.isFinite(injected) && injected > 0) {
    return Math.min(2, Math.max(1, Math.round(injected)));
  }
  if (typeof wx !== "undefined" && typeof wx.getWindowInfo === "function") {
    const raw = wx.getWindowInfo().pixelRatio || 2;
    return Math.min(2, Math.max(1, Math.round(raw)));
  }
  return 2;
}

function loadCanvasImage(
  canvas: Canvas2DNode,
  src: string,
  timeoutMs = 4000
): Promise<CanvasImageLike | null> {
  if (!src) {
    return Promise.resolve(null);
  }
  return new Promise((resolve) => {
    let settled = false;
    const finish = (img: CanvasImageLike | null) => {
      if (!settled) {
        settled = true;
        resolve(img);
      }
    };
    const timer = setTimeout(() => finish(null), timeoutMs);
    try {
      const img = canvas.createImage();
      img.onload = () => {
        clearTimeout(timer);
        finish(img);
      };
      img.onerror = () => {
        clearTimeout(timer);
        finish(null);
      };
      img.src = src;
    } catch {
      clearTimeout(timer);
      finish(null);
    }
  });
}

function wrapTextLines(
  ctx: PosterCanvas2DContext,
  text: string,
  maxWidth: number,
  maxLines: number
): string[] {
  const cleaned = (text || "").trim();
  if (!cleaned) {
    return [];
  }
  const lines: string[] = [];
  let current = "";

  for (let i = 0; i < cleaned.length; i += 1) {
    const ch = cleaned[i];
    const next = current + ch;
    if (ctx.measureText(next).width > maxWidth && current.length > 0) {
      lines.push(current);
      current = ch;
      if (lines.length >= maxLines) {
        break;
      }
    } else {
      current = next;
    }
  }
  if (lines.length < maxLines && current) {
    lines.push(current);
  }
  return lines.slice(0, maxLines);
}

function drawGridPlaceholder(
  ctx: PosterCanvas2DContext,
  x: number,
  y: number,
  w: number,
  h: number,
  bg: string,
  label: string
) {
  ctx.fillStyle = bg;
  ctx.fillRect(x, y, w, h);
  ctx.strokeStyle = "#D5E0D9";
  ctx.lineWidth = 1;
  ctx.strokeRect(x, y, w, h);

  // Subtle cross hairline simulating Tianzige exercise grid
  ctx.beginPath();
  ctx.moveTo(x + Math.round(w / 2), y);
  ctx.lineTo(x + Math.round(w / 2), y + h);
  ctx.moveTo(x, y + Math.round(h / 2));
  ctx.lineTo(x + w, y + Math.round(h / 2));
  ctx.stroke();

  ctx.fillStyle = "#4D6258";
  ctx.font = "18px sans-serif";
  ctx.fillText(label, x + 24, y + Math.round(h / 2) + 6);
}

function drawImageCover(
  ctx: PosterCanvas2DContext,
  img: CanvasImageLike,
  dx: number,
  dy: number,
  dw: number,
  dh: number
) {
  const iw = Math.max(1, img.width);
  const ih = Math.max(1, img.height);
  const scale = Math.max(dw / iw, dh / ih);
  const sw = Math.round(dw / scale);
  const sh = Math.round(dh / scale);
  const sx = Math.max(0, Math.round((iw - sw) / 2));
  const sy = Math.max(0, Math.round((ih - sh) / 2));
  ctx.drawImage(img as unknown as string, sx, sy, sw, sh, dx, dy, dw, dh);
}

function drawQrFallbackBadge(
  ctx: PosterCanvas2DContext,
  cx: number,
  cy: number
) {
  ctx.fillStyle = "#E3F3ED";
  ctx.beginPath();
  ctx.arc(cx, cy, 52, 0, Math.PI * 2);
  ctx.fill();

  ctx.strokeStyle = "#146C54";
  ctx.lineWidth = 4;
  ctx.beginPath();
  ctx.arc(cx, cy, 44, 0, Math.PI * 2);
  ctx.stroke();

  ctx.fillStyle = "#146C54";
  ctx.fillRect(cx - 18, cy - 18, 14, 14);
  ctx.fillRect(cx + 4, cy - 18, 14, 14);
  ctx.fillRect(cx - 18, cy + 4, 14, 14);
  ctx.fillRect(cx + 4, cy + 4, 14, 14);
}

export async function drawPrivacyProgressPoster(
  canvas: Canvas2DNode,
  poster: ProgressPosterPayload,
  options: PosterRenderOptions = {}
): Promise<void> {
  const dpr = resolvePixelRatio(options.pixelRatio);
  const imageTimeoutMs = options.imageTimeoutMs ?? 4000;
  canvas.width = POSTER_WIDTH * dpr;
  canvas.height = POSTER_HEIGHT * dpr;

  const ctx = canvas.getContext("2d");
  ctx.save();
  ctx.scale(dpr, dpr);

  // 1) Eye-comfort paper background & forest-green header
  ctx.fillStyle = "#F4F7F4";
  ctx.fillRect(0, 0, POSTER_WIDTH, POSTER_HEIGHT);

  ctx.fillStyle = "#146C54";
  ctx.fillRect(0, 0, POSTER_WIDTH, 200);

  ctx.fillStyle = "#FEF3C7";
  ctx.font = "bold 22px sans-serif";
  ctx.fillText(`伴读学 · ${poster.theme_label}`, 32, 54);

  ctx.fillStyle = "#FFFFFF";
  ctx.font = "bold 36px sans-serif";
  const headlineLines = wrapTextLines(ctx, poster.headline, 496, 1);
  ctx.fillText(headlineLines[0] || `${poster.student_nickname} 同学进步打卡`, 32, 114);

  ctx.fillStyle = "#E3F3ED";
  ctx.font = "20px sans-serif";
  ctx.fillText(`${poster.grade_label} · 隐私脱敏保护中（不展示真名与日校班级）`, 32, 162);

  // 2) Core 3-column metrics card
  ctx.fillStyle = "#FFFFFF";
  ctx.fillRect(28, 222, 504, 188);
  ctx.strokeStyle = "#D5E0D9";
  ctx.lineWidth = 2;
  ctx.strokeRect(28, 222, 504, 188);

  ctx.fillStyle = "#16231D";
  ctx.font = "bold 24px sans-serif";
  ctx.fillText(poster.highlight_tagline || "高效专注 + 错题当场清零", 48, 266);

  const metrics = (poster.metrics || []).slice(0, 3);
  const colPositions = [48, 212, 376];
  metrics.forEach((metric, idx) => {
    const colX = colPositions[idx] || 48;
    ctx.fillStyle = "#146C54";
    ctx.font = "bold 34px sans-serif";
    ctx.fillText(`${metric.value}${metric.unit}`, colX, 326);

    ctx.fillStyle = "#43574E";
    ctx.font = "19px sans-serif";
    ctx.fillText(metric.label, colX, 360);
  });

  // Badge pill summary strip inside metrics card (clipped safely within 464px width)
  const badgeNames = (poster.unlocked_badges || [])
    .slice(0, 3)
    .map((b) => `「${b.name}」`)
    .join(" ");
  ctx.fillStyle = "#B45309";
  ctx.font = "18px sans-serif";
  const badgeStripText = badgeNames
    ? `已点亮勋章：${badgeNames}`
    : "坚持每日作业习惯 · 点滴进步看得见";
  const badgeLines = wrapTextLines(ctx, badgeStripText, 464, 1);
  ctx.fillText(badgeLines[0] || "", 48, 394);

  // 3) Handwriting comparison / sanitized excerpt card
  ctx.fillStyle = "#FFFFFF";
  ctx.fillRect(28, 428, 504, 216);
  ctx.strokeStyle = "#D5E0D9";
  ctx.lineWidth = 2;
  ctx.strokeRect(28, 428, 504, 216);

  const earlyUrl = poster.handwriting_comparison?.early?.signed_url || "";
  const latestUrl = poster.handwriting_comparison?.latest?.signed_url || "";

  if (poster.handwriting_comparison?.available && (earlyUrl || latestUrl)) {
    ctx.fillStyle = "#16231D";
    ctx.font = "bold 22px sans-serif";
    ctx.fillText("局部书写样本前后对比（田字格实拍裁剪）", 48, 464);

    const [earlyImg, latestImg] = await Promise.all([
      loadCanvasImage(canvas, earlyUrl, imageTimeoutMs),
      loadCanvasImage(canvas, latestUrl, imageTimeoutMs)
    ]);

    const earlyDate = poster.handwriting_comparison?.early?.report_date || "入托初期";
    const latestDate = poster.handwriting_comparison?.latest?.report_date || "最新样本";

    ctx.fillStyle = "#4D6258";
    ctx.font = "17px sans-serif";
    ctx.fillText(`初期基准 · ${earlyDate}`, 48, 492);
    ctx.fillStyle = "#146C54";
    ctx.font = "bold 17px sans-serif";
    ctx.fillText(`最新工整 · ${latestDate}`, 296, 492);

    if (earlyImg && earlyImg.width > 4 && earlyImg.height > 4) {
      drawImageCover(ctx, earlyImg, 48, 502, 216, 124);
    } else {
      drawGridPlaceholder(ctx, 48, 502, 216, 124, "#EFF4F0", "入托初期字迹样本");
    }

    if (latestImg && latestImg.width > 4 && latestImg.height > 4) {
      drawImageCover(ctx, latestImg, 296, 502, 216, 124);
    } else {
      drawGridPlaceholder(ctx, 296, 502, 216, 124, "#E3F3ED", "最新工整字迹样本");
    }
  } else {
    ctx.fillStyle = "#16231D";
    ctx.font = "bold 22px sans-serif";
    ctx.fillText("老师审核寄语与习惯亮点", 48, 468);

    ctx.fillStyle = "#EFF4F0";
    ctx.fillRect(48, 486, 464, 136);

    ctx.fillStyle = "#16231D";
    ctx.font = "22px sans-serif";
    const lines = wrapTextLines(ctx, poster.teacher_excerpt, 424, 3);
    lines.forEach((line, idx) => {
      ctx.fillText(line, 68, 528 + idx * 36);
    });
  }

  // 4) Bottom referral sun-code card
  ctx.fillStyle = "#FFFFFF";
  ctx.fillRect(28, 662, 504, 150);
  ctx.strokeStyle = "#D5E0D9";
  ctx.lineWidth = 2;
  ctx.strokeRect(28, 662, 504, 150);

  ctx.fillStyle = "#16231D";
  ctx.font = "bold 21px sans-serif";
  const captionTitleLines = wrapTextLines(
    ctx,
    poster.qrcode.caption_title || "长按扫码 · 免费测一测孩子错题薄弱点",
    336,
    1
  );
  ctx.fillText(captionTitleLines[0] || "", 48, 708);

  ctx.fillStyle = "#B45309";
  ctx.font = "19px sans-serif";
  const subLines = wrapTextLines(ctx, poster.qrcode.caption_subtitle, 336, 2);
  subLines.forEach((line, idx) => {
    ctx.fillText(line, 48, 742 + idx * 28);
  });

  ctx.fillStyle = "#4D6258";
  ctx.font = "16px sans-serif";
  ctx.fillText(`专属推荐码：${poster.qrcode.scene}`, 48, 796);

  // Draw real WechatGateway QR code (with vector ring fallback for 1x1 dev placeholder PNG)
  const qrSrc = poster.qrcode.data_uri || poster.qrcode.media_asset?.signed_url || "";
  const qrImg = await loadCanvasImage(canvas, qrSrc, imageTimeoutMs);
  if (qrImg && qrImg.width > 4 && qrImg.height > 4) {
    ctx.drawImage(qrImg as unknown as string, 404, 680, 112, 112);
  } else {
    drawQrFallbackBadge(ctx, 460, 736);
  }

  ctx.restore();
}
