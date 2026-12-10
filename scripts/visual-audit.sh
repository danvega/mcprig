#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Gate 7 (On-Demand / Major-Change): Automated Visual Screen & Sheet Audit
# Captures every primary screen and modal sheet offscreen (zero TCC prompts),
# fails deterministically if any sheet overflows horizontally, and writes PNGs
# to .factory/visual-audit/ for multimodal visual judge inspection.
# ==============================================================================

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

OUT_DIR="${1:-$ROOT_DIR/.factory/visual-audit}"
APP_BIN="$ROOT_DIR/.factory/derived-data/Build/Products/Release/Switchboard.app/Contents/MacOS/Switchboard"

if [[ ! -x "$APP_BIN" ]]; then
  echo "[visual-audit] Release app not built yet — running scripts/release-preflight.sh..."
  ./scripts/release-preflight.sh
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

echo "============================================================"
echo " Gate 7: Automated Visual Screen & Sheet Audit"
echo " Output: $OUT_DIR"
echo "============================================================"

set +e
"$APP_BIN" --visual-audit "$OUT_DIR"
AUDIT_EXIT=$?
set -e

python3 - "$OUT_DIR/manifest.json" <<'PY'
import json, sys, os
path = sys.argv[1]
if not os.path.exists(path):
    print("[visual-audit] ERROR: manifest.json was not generated!")
    sys.exit(1)
data = json.load(open(path))
print(f"Captured {data['totalScreens']} screens/sheets ({data['overflowCount']} overflow failures):")
for s in data["screens"]:
    icon = "PASS" if s["status"] == "PASS" else "FAIL [OVERFLOW]"
    print(f"  [{icon:15}] {s['file']:28} target={int(s['targetWidth'])}x{int(s['targetHeight'])}  fitting={int(s['fittingWidth'])}x{int(s['fittingHeight'])}")
PY

if [[ "$AUDIT_EXIT" -ne 0 ]]; then
  echo ""
  echo "[visual-audit] FAILED: One or more screens/sheets overflowed their bounds!"
  exit 1
fi

echo ""
echo "[visual-audit] PASSED deterministic bounds check — PNGs ready for visual review at:"
echo "  $OUT_DIR"
