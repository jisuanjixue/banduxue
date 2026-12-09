# Coding & Verification Standards

Single source of truth for implementing tickets and running the `/code-review` Standards axis on **伴读学** (WeChat Native Mini Program + Ruby on Rails 8 API).

## Architecture & module discipline

- **Respect ADRs first**: read `docs/adr/0001-single-native-miniprogram-and-rails8-api.md` and `docs/adr/0002-openai-compatible-open-source-ai-gateway.md` before introducing new gems, gateways, or client frameworks.
- **Keep Mini Program pages thin**: place domain state machines, authorization checks, quota enforcement, and report/point calculations inside Rails 8 deep modules; treat WXML/TS pages as rendering and input capture layers.
- **Use ubiquitous language**: name models, routes, copy, and tests with the exact canonical terms from `GLOSSARY.md` (`Campus`, `SchoolClass`, `CareGroup`, `Student`, `Parent`, `Tutor`, `Manager`, `DailyReport`, `NextDayNote`, `MistakeRecord`, `PracticeSheet`, `HabitPoints`, `HandwritingSample`, `GrowthReport`, `GuestDiagnosis`, `TrialPass`).

## External seams (Ports & Adapters)

Route every third-party call through its injected gateway port; keep external network traffic disabled in tests:

1. **`AiGateway`** — encapsulates `transcribe_voice` (`SenseVoiceSmall`), `analyze_study_images` (`Qwen2.5-VL`), and `compose_educational_content` (`Qwen / DeepSeek`).
   - Production uses an OpenAI-compatible HTTP adapter configured via environment variables (cloud host or local `Ollama`).
   - Enforce a **15-second hard timeout**; on timeout or error, transition the report to `ai_fallback` so tutors can retry or apply a grade-band standard template immediately.
   - Tests and offline dev inject `FakeAiAdapter`, including deterministic timeout/failure hooks.
2. **`WechatGateway`** — encapsulates phone login exchange, Service Account template push, unlimited referral QR codes, and UGC text/image content moderation.
   - Tests and pre-license local dev inject `FakeWechatAdapter` so every role flow runs end-to-end before official WeChat verification completes.

## Hard product, privacy & compliance invariants

- **Human-in-the-loop gate**: transition `DailyReport` and `GrowthReport` to `sent` (and trigger parent visibility, template push, or atomic `HabitPoints` award) exclusively through an explicit Tutor or Manager confirmation action.
- **Minor media privacy**: store all homework, mistake, handwriting, and PDF files in private object storage buckets; issue short-lived signed URLs only after verifying the requester's role and student relationship.
- **Role & lifecycle enforcement**:
  - Allow one phone number to hold multiple roles (`manager`, `tutor`, `parent`) and switch active perspective.
  - Enforce max **6** bound parents per student; enforce max **2** free `GuestDiagnosis` runs per guest phone number.
  - Block new attendance/daily-report writes for `expired` students while keeping historical reports, mistakes, and growth reports read-only accessible to their bound parents.
- **WeChat tool-category compliance**: keep all user-facing copy focused on attendance check-in, habit cultivation, homework completion logs, and growth archives; route all user-submitted text and images through `WechatGateway` content moderation; keep tuition payment and discipline-training marketing copy out of Phase 1.

## Testing standard

- **Primary test seam**: write Rails HTTP JSON request integration tests running against real local PostgreSQL, inline `Solid Queue`, and local `Active Storage`, with `FakeAiAdapter` and `FakeWechatAdapter` injected at the two external seams.
- **Assert observable outcomes**: verify HTTP status, response JSON, authorization rejections, state transitions across follow-up reads, and valid non-empty A4 PDF binaries. Keep tests decoupled from private methods and internal SQL structure.
- **Completion bar per ticket**: every acceptance checkbox in the ticket passes at the HTTP request seam, typechecks/lints cleanly, and leaves zero unhandled TODOs or stray debug logs.
