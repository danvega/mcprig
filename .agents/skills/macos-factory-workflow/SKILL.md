---
name: macos-factory-workflow
description: Operating playbook for building, testing, evaluating, and judging production-grade native macOS apps using the macOS Personal Software Factory.
---

# macOS Personal Software Factory Workflow

Follow this closed-loop process for every feature or milestone:

1. **Spec & Invariants**: Define the user flow, data model, failure modes, and security boundary in docs before writing code.
2. **Core First (TDD)**: Implement pure domain logic in `*Core` (zero SwiftUI/AppKit imports) with deterministic unit tests covering happy paths, malformed input, and failure recovery.
3. **Thin Native UI**: Build SwiftUI views against `@MainActor @Observable` view models with keyboard shortcuts, semantic colors, and accessibility identifiers.
4. **Run Deterministic Gates**: Execute `./scripts/factory-gate.sh`. Fix every hygiene violation, SwiftLint warning, compiler warning, test failure, eval failure, and bundle preflight error.
5. **Run Adversarial Judge Panel**: Spawn read-only review subagents using the rubrics in `factory/judges/` (`architecture-judge.md`, `security-judge.md`, `hig-ux-judge.md`).
6. **Remediate & Re-Gate**: Fix all `[CRITICAL]` and `[MAJOR]` judge findings, then re-run `./scripts/factory-gate.sh` until every gate is green and every judge passes (>= 4.0/5.0, 0 Critical).
