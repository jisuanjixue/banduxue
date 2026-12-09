## Project context pointers

Load only the document whose branch matches your current task:

- **Backend logic, Rails 8 API, tests, or `/code-review`** → read `docs/agents/coding-standards.md` for architecture seams (`AiGateway`, `WechatGateway`), testing rules, and hard privacy/compliance invariants.
- **WeChat Mini Program UI, WXML/WXSS, or Canvas/PDF views** → read `docs/agents/ui-standards.md` for the locked **Variant A** 4-Tab layout, visual tokens, SVG icon discipline, and prototype reference.
- **Active MVP scope & vertical tickets** → read `.scratch/mvp-evening-care-miniprogram/spec.md` and the target ticket in `.scratch/mvp-evening-care-miniprogram/issues/`.

## Agent skills

### Issue tracker

Local markdown files under `.scratch/<feature-slug>/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five canonical roles (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context (`GLOSSARY.md` and `docs/adr/` at the repo root). See `docs/agents/domain.md`.
