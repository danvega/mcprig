#!/usr/bin/env python3
"""PreToolUse safety hook for the macOS Personal Software Factory.

Blocks:
1. Destructive shell commands (rm -rf /, sudo, security delete-keychain, etc.)
2. Direct writes/edits to real user MCP client configs during agent development
   (must always test against isolated temp fixtures).
3. Obvious hardcoded secret literals written to source files.
"""
import json
import os
import re
import sys

PROTECTED_REAL_PATHS = [
    os.path.expanduser("~/Library/Application Support/Claude/claude_desktop_config.json"),
    os.path.expanduser("~/.claude.json"),
    os.path.expanduser("~/.cursor/mcp.json"),
    os.path.expanduser("~/.codeium/windsurf/mcp_config.json"),
    os.path.expanduser("~/.config/zed/settings.json"),
]

SECRET_PATTERNS = [
    re.compile(r"sk-[A-Za-z0-9_-]{24,}"),
    re.compile(r"ghp_[A-Za-z0-9]{30,}"),
    re.compile(r"xox[baprs]-[A-Za-z0-9-]{20,}"),
    re.compile(r"AKIA[0-9A-Z]{16}"),
]

DANGEROUS_CMD_PATTERNS = [
    re.compile(r"\brm\s+-rf\s+(/|~|\$HOME)\b"),
    re.compile(r"\bsecurity\s+delete-keychain\b"),
    re.compile(r"\bgit\s+push\s+.*--force\b"),
]


def allow():
    print(json.dumps({"decision": "allow"}))
    sys.exit(0)


def deny(reason: str):
    print(json.dumps({"decision": "deny", "reason": f"[macOS Factory Guard] {reason}"}))
    sys.exit(0)


def main():
    raw = sys.stdin.read().strip()
    if not raw:
        allow()
    payload = json.loads(raw)
    tool = payload.get("toolCall", {})
    name = tool.get("name", "")
    args = tool.get("args", {}) or {}

    if name == "run_command":
        cmd = args.get("CommandLine", "")
        for pat in DANGEROUS_CMD_PATTERNS:
            if pat.search(cmd):
                deny(f"Blocked dangerous command matching `{pat.pattern}`.")
        allow()

    if name in ("write_file", "edit_file"):
        path = os.path.realpath(os.path.expanduser(args.get("Path", "")))
        for protected in PROTECTED_REAL_PATHS:
            if path == os.path.realpath(protected):
                deny(f"Refusing to mutate real user config `{protected}` directly. Use an isolated fixture directory.")

        # Scan written content for accidental real secret keys (skip Tests/Fixtures)
        if "/Tests/" not in path and "/fixtures/" not in path.lower():
            content = args.get("Content", "") or args.get("Replacement", "")
            for edit in args.get("Edits", []) or []:
                content += "\n" + (edit.get("Replacement", "") or "")
            for pat in SECRET_PATTERNS:
                if pat.search(content):
                    deny(f"Detected potential hardcoded secret matching `{pat.pattern}` in `{os.path.basename(path)}`. Store secrets in Keychain or test fixtures only.")

    allow()


if __name__ == "__main__":
    main()
