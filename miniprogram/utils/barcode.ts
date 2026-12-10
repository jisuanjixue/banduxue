// Zero-dependency Code 39 1D barcode SVG data URI generator for scannable electronic
// TrialPass verification codes (compatible with WeChat native wx.scanCode).
// Every character pattern has 9 elements (bar, space, bar, space, bar, space, bar, space, bar)
// encoded as 'n' (narrow = 2 units) or 'w' (wide = 5 units).
const CODE39_PATTERNS: Record<string, string> = {
  "0": "nnnwwnwnn",
  "1": "wnnwnnnnw",
  "2": "nnwwnnnnw",
  "3": "wnwwnnnnn",
  "4": "nnnwwnnnw",
  "5": "wnnwwnnnn",
  "6": "nnwwwnnnn",
  "7": "nnnwnnwnw",
  "8": "wnnwnnwnn",
  "9": "nnwwnnwnn",
  A: "wnnnnwnnw",
  B: "nnwnnwnnw",
  C: "wnwnnwnnn",
  D: "nnnnwwnnw",
  E: "wnnnwwnnn",
  F: "nnwnwwnnn",
  G: "nnnnnwwnw",
  H: "wnnnnwwnn",
  I: "nnwnnwwnn",
  J: "nnnnwwwnn",
  K: "wnnnnnnww",
  L: "nnwnnnnww",
  M: "wnwnnnnwn",
  N: "nnnnwnnww",
  O: "wnnnwnnwn",
  P: "nnwnwnnwn",
  Q: "nnnnnnwww",
  R: "wnnnnnwwn",
  S: "nnwnnnwwn",
  T: "nnnnwnwwn",
  U: "wwnnnnnnw",
  V: "nwwnnnnnw",
  W: "wwwnnnnnn",
  X: "nwnnwnnnw",
  Y: "wwnnwnnnn",
  Z: "nwwnwnnnn",
  "-": "nwnnnnwnw",
  "*": "nwnnwnwnn"
};

export function buildCode39SvgDataUri(rawCode: string, barColor = "#16231D"): string {
  const cleaned = rawCode.toUpperCase().replace(/[^0-9A-Z-]/g, "");
  if (!cleaned) {
    return "";
  }

  const encoded = `*${cleaned}*`;
  const narrow = 2;
  const wide = 5;
  const quietZone = 12;
  const height = 52;

  let x = quietZone;
  const rects: string[] = [];

  for (let c = 0; c < encoded.length; c += 1) {
    const pattern = CODE39_PATTERNS[encoded[c]];
    if (!pattern) {
      continue;
    }
    for (let i = 0; i < pattern.length; i += 1) {
      const width = pattern[i] === "w" ? wide : narrow;
      if (i % 2 === 0) {
        rects.push(`<rect x="${x}" y="0" width="${width}" height="${height}" fill="${barColor}"/>`);
      }
      x += width;
    }
    // Narrow inter-character gap
    x += narrow;
  }

  const totalWidth = x + quietZone;
  const svg =
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${totalWidth} ${height}" ` +
    `preserveAspectRatio="none"><rect width="${totalWidth}" height="${height}" fill="#FFFFFF"/>` +
    `${rects.join("")}</svg>`;

  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
}
