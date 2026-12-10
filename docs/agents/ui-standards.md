# UI Standards (Locked Variant A)

Single source of truth for all WeChat Native Mini Program pages across Tickets `01`–`18`.

## Reference prototype & verdict

- **Approved layout**: **Variant A — 经典底部 Tab 流水线** (validated in the archived static prototype on branch `prototype/miniprogram-ui`).
- **Why Variant A**: matches WeChat muscle memory for tutors working one-handed during evening rush hour and for parents/grandparents reading daily progress, while separating core workflows cleanly across fixed bottom tabs.
- **Prototype boundary**: the throwaway static prototype (`prototypes/miniprogram-ui/`) has been archived to branch `prototype/miniprogram-ui` and removed from `main` in Ticket `18`; production screens live exclusively in native WXML / WXSS / TypeScript under `miniprogram/`.

## Role navigation map (4-Tab structure)

- **辅导老师端 (Tutor)**: `接校日报` | `班级作业` | `错题巩固` | `切换视角`
- **家长端 (Parent)**: `今日学情` | `错题档案` | `成长积分` | `家人与邀请` (with compact top child-switcher pill bar for multi-child families)
- **店长端 (Manager)**: `督办看板` | `学员续期` | `试托线索` | `校区组织`
- **未报名访客端 (Guest)**: single-column conversion flow with zero bottom tabs (referrer endorsement banner → phone-auth 2-quota AI diagnosis → `试托体验卡` claim card)

Keep a compact role-perspective pill on the left of the custom/native top header whenever the signed-in phone holds multiple roles.

## Design tokens

Define once in global `app.wxss` and consume semantically everywhere:

| Token | Hex | Role |
| --- | --- | --- |
| `--paper-bg` | `#F4F7F4` | Eye-comfort exercise-book page background |
| `--surface` | `#FFFFFF` | Primary card and modal surface |
| `--forest-primary` | `#146C54` | Primary action, active tab, verified status |
| `--forest-soft` | `#E3F3ED` | Positive badge and unlocked medal tint |
| `--amber-warm` / `--amber-soft` | `#B45309` / `#FEF3C7` | Habit points, pinned `明日叮嘱`, renewal cues |
| `--coral-mistake` / `--coral-soft` | `#C83E37` / `#FEECEB` | Mistake records, 15s AI fallback, unsent-report alerts |
| `--ink-strong` / `--ink-secondary` | `#16231D` / `#43574E` | Primary and secondary readable text (`>= 4.5:1` contrast) |

## Craft, layout & accessibility floor

- **Vector icons only**: use consistent stroke-width (`1.8`) inline SVG / vector icon assets for all tabs, badges, and buttons; keep decorative icons paired with text labels; omit emojis from UI chrome.
- **Ergonomics & numerals**: size every tappable control to `>= 44×44px` (`88rpx`), apply `font-variant-numeric: tabular-nums` to timers, attendance counts, expiry dates, and point ledgers, and use stable color/opacity press states without layout shift.
- **Safe areas & small screens**: verify layouts at `375px` width with zero horizontal overflow, clear the WeChat top-right capsule, and pad scrollable content above bottom TabBars and fixed CTA bars with `env(safe-area-inset-bottom)`.
- **Clarity**: pair every status color with explicit Chinese text labels; keep forms labeled visibly with inline validation near each field; default privacy progress posters (Canvas 2:3) to nickname-only display with legal name and full `日校班级` omitted.
