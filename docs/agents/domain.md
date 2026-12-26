# Domain Docs

How engineering skills consume this repo's domain documentation when exploring the codebase.

## Before exploring, read these

- **`GLOSSARY.md`** at the repo root.
- **`docs/adr/NNNN-*.md`**: read the ADRs that touch the area you are about to work in.

If either is absent, **proceed silently**. The `/domain-modeling` skill updates them lazily when terms or decisions crystallise.

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, refactor proposal, hypothesis, or test name), use the exact term defined in `GLOSSARY.md`.

If a needed concept is absent from the glossary, note it for `/domain-modeling` rather than inventing an ad-hoc synonym.

## Flag ADR conflicts

When a proposal contradicts an existing ADR, surface the conflict explicitly:

> _Contradicts ADR-0008 (campus isolation), worth reopening because…_
