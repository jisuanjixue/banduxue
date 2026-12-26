# Coding & Verification Standards

Authoritative rules for implementing features and running the `/code-review` Standards axis on **伴读学** (WeChat Native Mini Program + Ruby on Rails 8 API).

## Architecture & module discipline

- **Respect ADRs first**: consult `docs/adr/` before introducing new gems, gateways, or client frameworks.
- **Deep Rails domain seams**: place authorization (`Access::Scope`), lifecycle guards (`Student#in_care_on?`), input parsing (`Input::IsoDate`, `Input::IntegerRange`), locking, and serialization inside deep domain modules (`Attendance::Desk`, `Organization::Directory`, `Students::Roster`, `DailyReports::ParentEngagement`, `Mistakes::SocraticGuideService`, `Memory::AuditQuery`); keep controllers as thin parameter-forwarding adapters.
- **SQL pushdown for manager feeds**: compute summary counts (`COUNT(*) FILTER`) and filter predicates in PostgreSQL before preloading associations; avoid loading whole tables into Ruby memory to filter or count.
- **Mini Program 3-layer seam**:
  - Put pure TypeScript state machines, form validation, and concurrency guards (`RequestGuard` / `ScopedAsyncController`) in `miniprogram/modules/*-flow.ts` with zero `wx.*` or `ApiClient` imports.
  - Put `ApiClient`, `showToast`/`showConfirm`, and `host.setData`/`triggerEvent` wiring in `miniprogram/adapters/*-wechat.ts`; route all device/media/clipboard calls through the never-reject `miniprogram/adapters/wechat-device.ts` seam.
  - Keep `miniprogram/components/*/index.ts` and `pages/*/index.ts` as thin forwarding adapters that call `flow.dispose()` in `detached()` / `onUnload()`; lock target `studentId` / `campusId` / `careGroupId` at mutation start to prevent cross-entity race overwrites.
- **Ubiquitous language**: name models, routes, copy, and tests with the canonical terms from `GLOSSARY.md`.

## External seams (Ports & Adapters)

Route every third-party call through its injected gateway port; inject fake adapters in tests and offline dev:

1. **`AiGateway`** — encapsulates `transcribe_voice` (`SenseVoiceSmall`), `analyze_study_images` (`Qwen2.5-VL`), and `compose_educational_content` (`Qwen / DeepSeek`).
   - Production uses an OpenAI-compatible HTTP adapter configured via env vars (cloud host or local `Ollama`).
   - Enforce a **15-second hard timeout** at the gateway seam; on timeout or error, transition the report to `ai_fallback` so tutors can retry or apply a grade-band standard template immediately.
   - Inject `FakeAiAdapter` (with deterministic timeout/failure hooks) in tests and offline dev.
2. **`WechatGateway`** — encapsulates phone login exchange, Service Account template push, webhook signature verification/XML parsing, unlimited referral QR codes, and UGC text/image content moderation.
   - Scope Manager notifications to the affected campus via `Access::Scope.managers_for_campus` (or `to: :brand_owners` for global alerts).
   - Inject `FakeWechatAdapter` in tests and pre-license local dev.

## Hard product, privacy & compliance invariants

- **Human-in-the-loop gate**: transition `DailyReport` and `GrowthReport` to `sent` (triggering parent visibility, template push, and atomic `HabitPoints` awards) exclusively through an explicit Tutor or Manager confirmation action.
- **Minor media privacy**: store all homework, mistake, handwriting, and PDF files in private storage; issue short-lived signed URLs only after `Access::Scope#authorize_media!` verifies role and student binding.
- **Role & lifecycle enforcement**:
  - Allow one phone number to hold multiple roles (`manager`, `tutor`, `parent`) and switch active perspective.
  - Enforce max **6** bound parents per student and max **2** free `GuestDiagnosis` runs per guest phone number.
  - Block new attendance/daily-report writes for `expired` students while keeping historical reports, mistakes, and growth reports read-only for bound parents.
- **WeChat tool-category compliance**: keep all user-facing copy focused on attendance check-in, habit cultivation, homework logs, and growth archives; moderate all user-submitted text and images via `Security::ContentModerationGuard`; exclude tuition payment and discipline-training marketing copy from Phase 1.

## Testing & verification bar

- **Primary test seam**: write Rails HTTP JSON request integration tests against real local PostgreSQL, inline `Solid Queue`, and local `Active Storage`, with `FakeAiAdapter` and `FakeWechatAdapter` injected at the two external seams.
- **Assert observable outcomes**: verify HTTP status, response JSON, authorization rejections, state transitions across follow-up reads, and valid non-empty A4 PDF binaries; keep tests decoupled from private methods and internal SQL.
- **Completion bar**: every acceptance criterion passes at the HTTP seam and `cd miniprogram && npx tsc --noEmit` exits cleanly.
