#!/usr/bin/env python3
"""PostToolUse hook: marks Swift edits as dirty so Stop gate knows to verify,
and runs fast single-file hygiene + SwiftLint checks into .factory/last-edit-check.log."""
import json
import os
import subprocess
import sys
import time


def main():
    raw = sys.stdin.read().strip()
    if not raw:
        print("{}")
        return
    payload = json.loads(raw)
    tool = payload.get("toolCall", {})
    args = tool.get("args", {}) or {}
    path = args.get("Path", "")
    cwd = payload.get("cwd", ".")

    if not path.endswith(".swift"):
        print("{}")
        return

    factory_dir = os.path.join(cwd, ".factory")
    os.makedirs(factory_dir, exist_ok=True)
    with open(os.path.join(factory_dir, "dirty-swift"), "w", encoding="utf-8") as f:
        f.write(f"{time.time()}\n{path}\n")

    # Fast single-file SwiftLint check if available
    cfg = os.path.join(cwd, ".swiftlint.yml")
    if os.path.exists(path) and os.path.exists(cfg):
        try:
            res = subprocess.run(
                ["swiftlint", "lint", "--config", cfg, "--quiet", path],
                capture_output=True,
                text=True,
                timeout=10,
            )
            log_path = os.path.join(factory_dir, "last-edit-check.log")
            with open(log_path, "w", encoding="utf-8") as lf:
                lf.write(res.stdout + res.stderr)
        except Exception:
            pass

    print("{}")


if __name__ == "__main__":
    main()
