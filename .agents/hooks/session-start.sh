#!/usr/bin/env bash
set -euo pipefail

# SessionStart hook: injects current factory status into the agent session.
INPUT="$(cat)"
CWD="$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(d.get("cwd","."))' "$INPUT" 2>/dev/null || echo ".")"

STATUS_FILE="$CWD/.factory/last-gate.json"
if [ -f "$STATUS_FILE" ]; then
  SUMMARY="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(f"Last factory gate: {d.get(\"status\",\"unknown\")} at {d.get(\"timestamp\",\"unknown\")} ({d.get(\"summary\",\"\")})")
' "$STATUS_FILE" 2>/dev/null || echo "Last factory gate: unreadable")"
else
  SUMMARY="Last factory gate: not yet run in this workspace."
fi

MSG="macOS Personal Software Factory active. $SUMMARY Remember: keep logic in *Core, never write plaintext secrets, and run ./scripts/factory-gate.sh before completing work."

python3 -c '
import json, sys
print(json.dumps({
  "injectSteps": [
    {"systemMessage": {"systemMessage": sys.argv[1]}}
  ]
}))
' "$MSG"
