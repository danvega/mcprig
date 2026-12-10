#!/usr/bin/env python3
"""Stop hook: blocks stopping if Swift code was modified since the last passing
factory-gate run, unless continuationActive is already true (preventing loops)."""
import json
import os
import sys


def main():
    raw = sys.stdin.read().strip()
    if not raw:
        print(json.dumps({"decision": "allow"}))
        return
    payload = json.loads(raw)

    # Never loop infinitely or interfere with cancel/error terminations
    if payload.get("continuationActive"):
        print(json.dumps({"decision": "allow"}))
        return
    if payload.get("terminationReason") != "NO_TOOL_CALL":
        print(json.dumps({"decision": "allow"}))
        return

    cwd = payload.get("cwd", ".")
    dirty_marker = os.path.join(cwd, ".factory", "dirty-swift")
    gate_file = os.path.join(cwd, ".factory", "last-gate.json")

    if not os.path.exists(dirty_marker):
        print(json.dumps({"decision": "allow"}))
        return

    dirty_mtime = os.path.getmtime(dirty_marker)
    if os.path.exists(gate_file):
        try:
            gate = json.load(open(gate_file, encoding="utf-8"))
            if gate.get("status") == "PASS" and os.path.getmtime(gate_file) >= dirty_mtime:
                print(json.dumps({"decision": "allow"}))
                return
        except Exception:
            pass

    print(json.dumps({
        "decision": "continue",
        "reason": "Swift files were edited since the last passing factory gate. Run `./scripts/factory-gate.sh` and fix any failures before finishing."
    }))


if __name__ == "__main__":
    main()
