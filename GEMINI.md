# macOS Personal Software Factory — Engineering Constitution

This repository is built and verified by the **macOS Personal Software Factory**. Every human and AI agent working in this codebase MUST uphold these invariants.

## 1. Architecture & Module Boundaries
- **Core vs. UI Separation**: Keep all business logic, file I/O, parsing, Keychain abstractions, networking/IPC, and domain models inside a pure SwiftPM library target (`*Core`) with **zero** `SwiftUI` or `AppKit` imports.
- **Thin UI Shell**: SwiftUI views bind to `@MainActor @Observable` view models and delegate side effects to injected actors/services from `*Core`.
- **No Massive Views**: Keep SwiftUI view files concise (< 350 lines) and extract reusable components cleanly.
- **Process Hygiene**: Any spawned `Process` / subprocess MUST have deterministic cleanup (`terminate()` on cancel/deinit/app-quit) and never leak zombie processes.

## 2. Swift 6 Strict Concurrency & Safety
- Compile with **Swift 6 language mode** and `-warnings-as-errors`.
- Zero force unwraps (`!`), zero force casts (`as!`), zero `try!` in production targets.
- Do not use `@unchecked Sendable` unless immediately preceded by a `// SAFETY: <invariant>` comment explaining the synchronization mechanism.
- Never use `print()` in production code — use `os.Logger` (`OSLog`) with proper privacy annotations (`.private` for anything potentially sensitive).

## 3. Security & User Data Safety
- **Zero Plaintext Secrets**: Never persist API keys, tokens, or passwords to `UserDefaults`, JSON files, SQLite, or logs. Use macOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) via the `SecretStore` protocol.
- **Atomic Config Mutations**: Before writing to any user configuration file (e.g., Claude Desktop, Cursor, Claude Code), ALWAYS:
  1. Validate the new content parses cleanly.
  2. Create a timestamped backup snapshot first.
  3. Preserve unknown keys and structure (lossless round-trip).
  4. Write atomically (`Data.write(to:options:.atomic)`).
- **Test Isolation**: Tests and evals MUST NEVER read or mutate real files under `~/Library/Application Support/` or `~/.config/` or `~/.claude*`. Always use isolated temporary directories.
- **Command Execution Safety**: Never pass untrusted input through `/bin/sh -c`. Launch executables directly with explicit `executableURL` and `arguments` arrays.

## 4. Native macOS Craft (HIG & Paid-App Polish)
- Every primary workflow has a keyboard shortcut (`⌘K`, `⌘R`, `⌘,`, `⌘1–5`, etc.).
- Provide a proper macOS `Settings` scene, `MenuBarExtra` (where appropriate), semantic system colors (Light + Dark mode), and clear empty/error states with actionable recovery buttons.
- All interactive controls include `.accessibilityIdentifier(...)` and clear `.accessibilityLabel(...)` / `.help(...)` tooltips.
- Respect `NSWorkspace` / Finder / Keychain idioms — make it feel like Proxyman, TablePlus, or Nova, never like a generic web wrapper.

## 5. Verification Before Stopping
Before finishing any implementation task, run `./scripts/factory-gate.sh` and ensure **100% pass** across:
1. Static Security & Hygiene Audit
2. SwiftLint (`--strict`)
3. Swift 6 Build (`-warnings-as-errors`)
4. Unit & Integration Tests
5. Behavioral Evals
6. App Bundle & Release Preflight (when Xcode project is present)
