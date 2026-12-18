# UI Standards (Locked Variant A)

Single source of truth for all WeChat Native Mini Program pages across Tickets `01`–`18`.

## Reference prototype & verdict

- **Approved layout**: **Variant A — 经典底部 Tab 流水线** (validated in the archived static prototype on branch `prototype/miniprogram-ui`).
- **Why Variant A**: matches WeChat muscle memory for tutors working one-handed during evening rush hour and for parents/grandparents reading daily progress, while separating core workflows cleanly across fixed bottom tabs.
- **Prototype boundary**: the throwaway static prototype (`prototypes/miniprogram-ui/`) has been archived to branch `prototype/miniprogram-ui` and removed from `main` in Ticket `18`; production screens live exclusively in native WXML / WXSS / TypeScript under `miniprogram/`.

## Role navigation map (4-Tab structure)

- **辅导老师端 (Tutor)**: `接校日报` | `班级作业` | `错题巩固` | `切换视角`
- **家长端 (Parent)**: `今日学情` | `错题档案` | `成长积分` | `家人与邀请` (with compact top child-switcher pill bar for multi-child families)
- **管理员端 (Manager)**: `督办看板` | `学员续期` | `试托线索` | `校区组织`
- **未报名访客端 (Guest)**: single-column conversion flow with zero bottom tabs (referrer endorsement banner → phone-auth 2-quota AI diagnosis → `试托体验卡` claim card)

Keep a compact role-perspective pill on the left of the custom/native top header whenever the signed-in phone holds multiple roles.

## Design tokens (Warm Stationery / ADR-0010)

Define once in global `app.wxss` and consume semantically everywhere:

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

- **Vector icons only**: use consistent stroke-width (`1.8`) inline SVG / vector icon assets for all tabs, badges, empty states, and buttons; keep decorative icons paired with text labels; omit emojis from UI chrome.
- **Anti-button-wall & anti-nesting grammar (ADR-0010)**: expose at most `2` core actions per business card and move secondary actions into a `··· 更多` `<overlay-sheet>` action menu; cap container nesting at 2 levels (use hairlines, warm-paper inset tints, or `6rpx` left semantic stripes instead of nested borders); replace squeezed 4-column KPI strips with `2×2` Bento grids; isolate multi-module tabs via top Segmented Controls; anchor drawer/modal submit buttons inside `<overlay-sheet>` `slot="footer"`.
- **Invisible hit-zone ergonomics & numerals**: size every tappable outer hit-zone (`-hit`, buttons, action triggers) to `>= 44×44px` (`88rpx`), while keeping inner `-visual` capsules sleek (`60–68rpx`); apply `font-variant-numeric: tabular-nums` to timers, attendance counts, expiry dates, and point ledgers; use stable color/opacity press states without `transform:` layout shift.
- **Safe areas & small screens**: verify layouts at `375px` width with zero horizontal overflow, clear the WeChat top-right capsule, and pad scrollable content above bottom TabBars and fixed CTA bars with `env(safe-area-inset-bottom)`.
- **Clarity**: pair every status color with explicit Chinese text labels; keep forms labeled visibly with inline validation near each field; default privacy progress posters (Canvas 2:3) to nickname-only display with legal name and full `日校班级` omitted.

## UI component library (TDesign Miniprogram / ADR-0011)

- **Sole library & theme bridge**: use pinned `tdesign-miniprogram` (MIT) styled exclusively via global `--td-*` CSS variables mapped to Warm Stationery tokens inside `miniprogram/app.wxss`. Keep `"style": "v2"` removed from `miniprogram/app.json`, and never import TDesign's `_index.wxss` or `_dark.wxss` (single light theme only).
- **Phase 1 component allowlist (7 components)**:
  - `t-popup` (wrapped strictly inside `<overlay-sheet>`; callers never import `t-popup` directly)
  - `t-toast`, `t-message`, `t-dialog` (routed through the unified feedback gateway rather than bare `wx.showToast` / `wx.showModal`)
  - `t-skeleton`, `t-loading` (wrapped strictly inside `<loading-skeleton>` with private presets; initial empty-state loading only, never wipe populated lists on refresh)
  - `t-image` (wrapped strictly inside `<media-photo>` with lazy loading and local SVG error fallback; private media/handwriting photos only, keep `<svg-icon>` and `guest-trial-pass-card` barcode native)
- **Native primitives kept in Phase 1**: local inline `<svg-icon>` (1.8 stroke-width, zero CDN font or Base64 font bundle), `<app-header>`, `<role-tabbar>`, `.segmented-bar`, `<picker>`, `<button>` (always carrying `.btn`), and no chart library.
- **Local npm setup & build**: after pulling dependencies, run `cd miniprogram && npm install`, then open `miniprogram/` in WeChat DevTools and run **「工具 → 构建 npm」** (`packNpmManually: false`). Keep `miniprogram/miniprogram_npm/` gitignored, retain `lazyCodeLoading: "requiredComponents"`, and monitor that the main package stays safely under `2 MB`.
