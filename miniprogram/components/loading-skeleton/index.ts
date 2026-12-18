// Deep module encapsulating TDesign t-skeleton row-col presets and t-loading indicator.
// Keeps all row-col arrays as private, module-level stable constants so callers never
// store static skeleton data or trigger repeated t-skeleton observer re-init() calls.

interface SkeletonCell {
  type?: "text" | "rect" | "circle";
  width?: string;
  height?: string;
  size?: string;
  marginRight?: string;
  marginLeft?: string;
  margin?: string;
  borderRadius?: string;
}

type SkeletonRowCol = Array<number | SkeletonCell | SkeletonCell[]>;
type SkeletonLayout = "stack" | "card" | "block";

interface SkeletonCardSpec {
  key: string;
  hero?: boolean;
  rowCol: SkeletonRowCol;
}

interface PresetConfig {
  layout: SkeletonLayout;
  cards: SkeletonCardSpec[];
}

const STATUS_CARD: SkeletonRowCol = [
  [
    { type: "text", width: "58%", height: "34rpx", marginRight: "0rpx" },
    { type: "rect", width: "28%", height: "42rpx", borderRadius: "999rpx", marginRight: "0rpx" }
  ],
  { type: "text", width: "44%", height: "24rpx" },
  { type: "rect", width: "100%", height: "72rpx", borderRadius: "18rpx" }
];

const LETTER_CARD: SkeletonRowCol = [
  [
    { type: "text", width: "52%", height: "34rpx", marginRight: "0rpx" },
    { type: "rect", width: "24%", height: "38rpx", borderRadius: "999rpx", marginRight: "0rpx" }
  ],
  [
    { type: "rect", width: "31%", height: "84rpx", borderRadius: "16rpx", marginRight: "0rpx" },
    { type: "rect", width: "31%", height: "84rpx", borderRadius: "16rpx", marginRight: "0rpx" },
    { type: "rect", width: "31%", height: "84rpx", borderRadius: "16rpx", marginRight: "0rpx" }
  ],
  { type: "text", width: "100%", height: "28rpx" },
  { type: "text", width: "92%", height: "28rpx" },
  { type: "text", width: "78%", height: "28rpx" },
  [
    { type: "rect", width: "31%", height: "160rpx", borderRadius: "16rpx", marginRight: "0rpx" },
    { type: "rect", width: "31%", height: "160rpx", borderRadius: "16rpx", marginRight: "0rpx" },
    { type: "rect", width: "31%", height: "160rpx", borderRadius: "16rpx", marginRight: "0rpx" }
  ]
];

const MISTAKE_CARD: SkeletonRowCol = [
  [
    { type: "rect", width: "88rpx", height: "44rpx", borderRadius: "12rpx", marginRight: "16rpx" },
    { type: "text", width: "52%", height: "32rpx", marginRight: "0rpx" },
    { type: "rect", width: "20%", height: "38rpx", borderRadius: "999rpx", marginRight: "0rpx" }
  ],
  { type: "text", width: "96%", height: "28rpx" },
  { type: "text", width: "72%", height: "26rpx" },
  { type: "rect", width: "100%", height: "88rpx", borderRadius: "18rpx" }
];

const GROWTH_REPORT: SkeletonRowCol = [
  [
    { type: "rect", width: "48%", height: "112rpx", borderRadius: "20rpx", marginRight: "0rpx" },
    { type: "rect", width: "48%", height: "112rpx", borderRadius: "20rpx", marginRight: "0rpx" }
  ],
  [
    { type: "rect", width: "48%", height: "200rpx", borderRadius: "18rpx", marginRight: "0rpx" },
    { type: "rect", width: "48%", height: "200rpx", borderRadius: "18rpx", marginRight: "0rpx" }
  ],
  { type: "text", width: "100%", height: "28rpx" },
  { type: "text", width: "76%", height: "28rpx" }
];

const BADGE_WALL: SkeletonRowCol = [
  [
    { type: "rect", width: "48%", height: "196rpx", borderRadius: "22rpx", marginRight: "0rpx" },
    { type: "rect", width: "48%", height: "196rpx", borderRadius: "22rpx", marginRight: "0rpx" }
  ],
  [
    { type: "rect", width: "48%", height: "196rpx", borderRadius: "22rpx", marginRight: "0rpx" },
    { type: "rect", width: "48%", height: "196rpx", borderRadius: "22rpx", marginRight: "0rpx" }
  ],
  { type: "rect", width: "100%", height: "72rpx", borderRadius: "16rpx" }
];

const LIST_ROWS: SkeletonRowCol = [
  [
    { type: "circle", size: "72rpx", marginRight: "20rpx" },
    { type: "text", width: "46%", height: "30rpx", marginRight: "0rpx" },
    { type: "rect", width: "22%", height: "36rpx", borderRadius: "999rpx", marginRight: "0rpx" }
  ],
  [
    { type: "circle", size: "72rpx", marginRight: "20rpx" },
    { type: "text", width: "52%", height: "30rpx", marginRight: "0rpx" },
    { type: "rect", width: "22%", height: "36rpx", borderRadius: "999rpx", marginRight: "0rpx" }
  ],
  [
    { type: "circle", size: "72rpx", marginRight: "20rpx" },
    { type: "text", width: "40%", height: "30rpx", marginRight: "0rpx" },
    { type: "rect", width: "22%", height: "36rpx", borderRadius: "999rpx", marginRight: "0rpx" }
  ]
];

const TWO_ROWS: SkeletonRowCol = [
  { type: "rect", width: "100%", height: "78rpx", borderRadius: "18rpx" },
  { type: "rect", width: "100%", height: "78rpx", borderRadius: "18rpx" }
];

const HERO_CARD: SkeletonRowCol = [
  [
    { type: "rect", width: "36%", height: "42rpx", borderRadius: "999rpx", marginRight: "0rpx" },
    { type: "rect", width: "24%", height: "34rpx", borderRadius: "999rpx", marginRight: "0rpx" }
  ],
  { type: "text", width: "86%", height: "42rpx" },
  { type: "text", width: "100%", height: "26rpx" },
  { type: "text", width: "78%", height: "26rpx" },
  { type: "rect", width: "72%", height: "32rpx", borderRadius: "999rpx" }
];

const CTA_CARD: SkeletonRowCol = [
  [
    { type: "text", width: "60%", height: "34rpx", marginRight: "0rpx" },
    { type: "rect", width: "26%", height: "40rpx", borderRadius: "999rpx", marginRight: "0rpx" }
  ],
  { type: "text", width: "82%", height: "24rpx" },
  { type: "rect", width: "100%", height: "84rpx", borderRadius: "18rpx" },
  { type: "rect", width: "100%", height: "88rpx", borderRadius: "20rpx" }
];

const BENTO_2X2: SkeletonRowCol = [
  [
    { type: "rect", width: "48%", height: "148rpx", borderRadius: "24rpx", marginRight: "0rpx" },
    { type: "rect", width: "48%", height: "148rpx", borderRadius: "24rpx", marginRight: "0rpx" }
  ],
  [
    { type: "rect", width: "48%", height: "148rpx", borderRadius: "24rpx", marginRight: "0rpx" },
    { type: "rect", width: "48%", height: "148rpx", borderRadius: "24rpx", marginRight: "0rpx" }
  ]
];

const PRESETS = {
  daily: {
    layout: "stack",
    cards: [
      { key: "status", rowCol: STATUS_CARD },
      { key: "letter", rowCol: LETTER_CARD }
    ]
  },
  mistakes: {
    layout: "stack",
    cards: [
      { key: "m1", rowCol: MISTAKE_CARD },
      { key: "m2", rowCol: MISTAKE_CARD }
    ]
  },
  guest: {
    layout: "stack",
    cards: [
      { key: "hero", hero: true, rowCol: HERO_CARD },
      { key: "cta", rowCol: CTA_CARD },
      { key: "pass", rowCol: TWO_ROWS }
    ]
  },
  roster: {
    layout: "stack",
    cards: [
      { key: "status", rowCol: STATUS_CARD },
      { key: "rows", rowCol: LIST_ROWS }
    ]
  },
  dashboard: {
    layout: "stack",
    cards: [
      { key: "hero", hero: true, rowCol: HERO_CARD },
      { key: "bento", rowCol: BENTO_2X2 },
      { key: "rows", rowCol: LIST_ROWS }
    ]
  },
  leads: {
    layout: "stack",
    cards: [
      { key: "l1", rowCol: STATUS_CARD },
      { key: "l2", rowCol: STATUS_CARD }
    ]
  },
  "trial-passes": {
    layout: "stack",
    cards: [
      { key: "cta", rowCol: CTA_CARD },
      { key: "rows", rowCol: TWO_ROWS }
    ]
  },
  "growth-report": {
    layout: "block",
    cards: [{ key: "report", rowCol: GROWTH_REPORT }]
  },
  "badge-wall": {
    layout: "block",
    cards: [{ key: "badges", rowCol: BADGE_WALL }]
  },
  list: {
    layout: "block",
    cards: [{ key: "rows", rowCol: LIST_ROWS }]
  },
  "two-rows": {
    layout: "block",
    cards: [{ key: "rows", rowCol: TWO_ROWS }]
  },
  modal: {
    layout: "block",
    cards: [
      { key: "top", rowCol: MISTAKE_CARD },
      { key: "bottom", rowCol: TWO_ROWS }
    ]
  },
  "card-rows": {
    layout: "card",
    cards: [{ key: "rows", rowCol: TWO_ROWS }]
  }
} as Record<string, PresetConfig>;

type SkeletonPreset = keyof typeof PRESETS;

function resolvePresetKey(value: string): SkeletonPreset {
  return Object.prototype.hasOwnProperty.call(PRESETS, value) ? value : "list";
}

Component({
  properties: {
    preset: {
      type: String,
      value: "list"
    },
    text: {
      type: String,
      value: ""
    }
  },

  data: {
    activePreset: "list" as SkeletonPreset,
    layout: PRESETS.list.layout as SkeletonLayout,
    cards: PRESETS.list.cards as SkeletonCardSpec[]
  },

  lifetimes: {
    attached() {
      const key = resolvePresetKey(this.properties.preset);
      if (key !== this.data.activePreset) {
        const config = PRESETS[key];
        this.setData({ activePreset: key, layout: config.layout, cards: config.cards });
      }
    }
  },

  observers: {
    preset(value: string) {
      const key = resolvePresetKey(value);
      if (key !== this.data.activePreset) {
        const config = PRESETS[key];
        this.setData({ activePreset: key, layout: config.layout, cards: config.cards });
      }
    }
  }
});
