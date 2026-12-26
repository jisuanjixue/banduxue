# UI Standards (Locked Variant A)

Authoritative visual, layout, and component rules for all WeChat Native Mini Program screens under `miniprogram/`. For TypeScript state-flow and adapter architecture, read `docs/agents/coding-standards.md`.

## Layout verdict

- **Locked layout**: **Variant A — 经典底部 Tab 流水线** — matches WeChat one-handed muscle memory for tutors during evening rush hour and for parents/grandparents reading daily progress.
- **Production boundary**: all production screens live exclusively in native WXML / WXSS / TypeScript under `miniprogram/`.

## Role navigation map (4-Tab structure)

- **辅导老师端 (Tutor)**: `接校日报` | `班级作业` | `错题巩固` | `切换视角`
- **家长端 (Parent)**: `今日学情` | `错题档案` | `成长积分` | `家人与邀请` (with compact top child-switcher pill bar for multi-child families)
- **管理员端 (Manager)**: `督办看板` | `学员续期` | `试托线索` | `校区组织`
- **未报名访客端 (Guest)**: single-column conversion flow with zero bottom tabs (referrer endorsement banner → phone-auth 2-quota AI diagnosis → `试托体验卡` claim card)

Show a compact role-perspective pill on the left of the top header whenever the signed-in phone holds multiple roles.

## Design tokens (Warm Stationery / ADR-0010)

Defined once in `miniprogram/app.wxss` and consumed semantically everywhere:

| Token | Hex | Role |
| --- | --- | --- |
| `--paper-bg` | `#F7F5F0` | Warm stationery rice-paper page canvas |
| `--surface` | `#FFFFFF` | Elevated card, drawer, and modal surface |
| `--forest-primary` | `#135D49` | Deep pine primary action, active tab, verified status |
| `--forest-soft` | `#E6F2EE` | Positive badge and unlocked medal tint |
| `--amber-warm` / `--amber-soft` | `#B45309` / `#FEF5E1` | Habit points, trial pass tickets, pinned `明日叮嘱`, renewal cues |
| `--coral-mistake` / `--coral-soft` | `#C83E37` / `#FDECEB` | Mistake records, 15s AI fallback, unsent-report alerts |
| `--ink-strong` / `--ink-secondary` | `#1C231F` / `#525E57` | Warm charcoal primary and secondary text (`>= 4.5:1` contrast) |

## Craft, anti-stacking & accessibility floor

- **Vector icons only**: use consistent `1.8` stroke-width `<svg-icon>` assets for all tabs, badges, empty states, and buttons; pair decorative icons with text labels and omit emojis from UI chrome.
- **Anti-button-wall & anti-nesting grammar (ADR-0010)**: expose at most `2` core actions per business card and place secondary actions inside a `··· 更多` `<overlay-sheet>` action menu; cap container nesting at 2 levels (use hairlines, warm-paper inset tints, or `6rpx` left semantic stripes); use `2×2` Bento grids for 4-metric KPI strips; isolate multi-module tabs via top Segmented Controls; anchor drawer/modal submit buttons inside `<overlay-sheet>` `slot="footer"`.
- **Hit-zone ergonomics & numerals**: size every tappable outer hit-zone (`-hit`, buttons, action triggers) to `>= 44×44px` (`88rpx`) while keeping inner `-visual` capsules sleek (`60–68rpx`); apply `font-variant-numeric: tabular-nums` to timers, attendance counts, expiry dates, and point ledgers; use stable color/opacity press states without `transform:` layout shift.
- **Safe areas & small screens**: verify layouts at `375px` width with zero horizontal overflow, clear the WeChat top-right capsule, and pad scrollable content above bottom TabBars and fixed CTA bars with `env(safe-area-inset-bottom)`.
- **Clarity & minor privacy**: pair every status color with explicit Chinese text labels; label forms visibly with inline validation near each field; default privacy progress posters (Canvas 2:3) to nickname-only display with legal full name and `日校班级` omitted.

## UI component library (TDesign Miniprogram / ADR-0011)

- **Sole library & theme bridge**: use pinned `tdesign-miniprogram` (MIT) styled exclusively via `--td-*` CSS variables mapped to Warm Stationery tokens in `miniprogram/app.wxss`. Keep `"style": "v2"` omitted from `miniprogram/app.json` and stay strictly single light theme (omit TDesign's `_index.wxss` and `_dark.wxss`).
- **Phase 1 component allowlist (7 components)**:
  - `t-popup` — wrapped exclusively inside `<overlay-sheet>`
  - `t-toast`, `t-message`, `t-dialog` — routed through `miniprogram/utils/feedback.ts` (use this instead of bare `wx.showToast` / `wx.showModal`)
  - `t-skeleton`, `t-loading` — wrapped exclusively inside `<loading-skeleton>` for initial empty-state loading (preserve populated lists during refresh)
  - `t-image` — wrapped exclusively inside `<media-photo>` for private media/handwriting photos (lazy loading + local SVG error fallback; keep `<svg-icon>` and `guest-trial-pass-card` barcode native)
- **Native primitives kept in Phase 1**: local inline `<svg-icon>` (`1.8` stroke-width, zero CDN or Base64 font bundle), `<app-header>`, `<role-tabbar>`, `.segmented-bar`, `<picker>`, `<button>` (carrying `.btn`), and no chart library.
- **Local npm build**: run `cd miniprogram && npm install`, then run **「工具 → 构建 npm」** in WeChat DevTools (`packNpmManually: false`). Keep `miniprogram/miniprogram_npm/` gitignored, retain `lazyCodeLoading: "requiredComponents"`, and keep the main package under `2 MB`.
