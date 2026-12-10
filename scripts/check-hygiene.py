#!/usr/bin/env python3
"""Deterministic Static Hygiene & Security Scanner for macOS Swift Projects.

Checks production Swift files (Sources/, App/) for invariants that SwiftLint
alone does not enforce:
1. Core module isolation: *Core targets must NOT import SwiftUI or AppKit.
2. No print() in production code (use os.Logger).
3. No @unchecked Sendable without an adjacent `// SAFETY:` justification.
4. No UserDefaults storing secret-looking keys (token/secret/apiKey/password).
5. No shell-interpolated `/bin/sh -c` or `/bin/zsh -c` invocations.
6. No hardcoded real API key patterns.
"""
import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
PROD_DIRS = ["Sources", "App"]

SECRET_LITERAL_PATTERNS = [
    ("Hardcoded OpenAI/Anthropic-style key", re.compile(r'["\']sk-[A-Za-z0-9_-]{24,}["\']')),
    ("Hardcoded GitHub PAT", re.compile(r'["\']ghp_[A-Za-z0-9]{30,}["\']')),
    ("Hardcoded Slack token", re.compile(r'["\']xox[baprs]-[A-Za-z0-9-]{20,}["\']')),
    ("Hardcoded AWS access key", re.compile(r'["\']AKIA[0-9A-Z]{16}["\']')),
]

PRINT_RE = re.compile(r'(?<!\.)\bprint\s*\(')
USERDEFAULTS_SECRET_RE = re.compile(
    r'UserDefaults[^;\n]*(?:api[_-]?key|secret|token|password|credential)', re.IGNORECASE
)
SHELL_EXEC_RE = re.compile(r'["\']/bin/(?:ba|z)?sh["\']')
UNCHECKED_SENDABLE_RE = re.compile(r'@unchecked\s+Sendable')
UI_IMPORT_RE = re.compile(r'^\s*import\s+(SwiftUI|AppKit|Cocoa)\b')


def collect_swift_files():
    files = []
    for d in PROD_DIRS:
        base = os.path.join(ROOT, d)
        if not os.path.isdir(base):
            continue
        for dirpath, _, filenames in os.walk(base):
            for fn in sorted(filenames):
                if fn.endswith(".swift"):
                    files.append(os.path.join(dirpath, fn))
    return files


def check_file(path: str):
    violations = []
    rel = os.path.relpath(path, ROOT)
    is_core = any(part.endswith("Core") for part in rel.split(os.sep))
    is_cli = any(part.endswith("CLI") for part in rel.split(os.sep))

    with open(path, "r", encoding="utf-8") as f:
        lines = f.readlines()

    for idx, line in enumerate(lines, start=1):
        stripped = line.strip()
        if stripped.startswith("//"):
            continue

        # Rule 1: Core module UI isolation
        if is_core and UI_IMPORT_RE.match(line):
            violations.append((rel, idx, "CORE_UI_IMPORT", f"*Core target must not import UI frameworks: `{stripped}`"))

        # Rule 2: No print() in non-CLI production code
        if not is_cli and PRINT_RE.search(line) and "// factory:allow-print" not in line:
            violations.append((rel, idx, "NO_PRINT", "Use `os.Logger` instead of `print()` in production code."))

        # Rule 3: @unchecked Sendable requires SAFETY comment
        if UNCHECKED_SENDABLE_RE.search(line):
            prev = lines[idx - 2].strip() if idx >= 2 else ""
            if "SAFETY:" not in line and "SAFETY:" not in prev:
                violations.append((rel, idx, "UNCHECKED_SENDABLE", "`@unchecked Sendable` requires an adjacent `// SAFETY: <reason>` comment."))

        # Rule 4: No secrets in UserDefaults
        if USERDEFAULTS_SECRET_RE.search(line):
            violations.append((rel, idx, "USERDEFAULTS_SECRET", "Never store secrets/tokens/passwords in UserDefaults; use SecretStore (Keychain)."))

        # Rule 5: No /bin/sh -c shell execution
        if SHELL_EXEC_RE.search(line) and "// factory:allow-shell" not in line:
            violations.append((rel, idx, "NO_SHELL_EXEC", "Avoid launching `/bin/sh` or `/bin/zsh`; pass explicit executableURL and arguments array."))

        # Rule 6: Hardcoded secret literals
        for label, pat in SECRET_LITERAL_PATTERNS:
            if pat.search(line):
                violations.append((rel, idx, "HARDCODED_SECRET", f"{label} detected."))

    return violations


def main():
    files = collect_swift_files()
    all_violations = []
    for path in files:
        all_violations.extend(check_file(path))

    print(f"[hygiene] Scanned {len(files)} production Swift files.")
    if all_violations:
        for rel, line, code, msg in all_violations:
            print(f"  ERROR [{code}] {rel}:{line}: {msg}")
        print(f"[hygiene] FAILED with {len(all_violations)} violation(s).")
        sys.exit(1)

    print("[hygiene] PASSED (0 violations).")


if __name__ == "__main__":
    main()
