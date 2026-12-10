#!/usr/bin/env bash
set -euo pipefail

# macOS Personal Software Factory — Deterministic Quality Gate Runner
# Runs all deterministic checks in order and writes structured status to .factory/last-gate.json.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

mkdir -p .factory
GATE_JSON=".factory/last-gate.json"
CACHE_DIR="$ROOT_DIR/.factory/caches"
mkdir -p "$CACHE_DIR/clang" "$CACHE_DIR/swiftpm" "$CACHE_DIR/derived"

RESULTS=()
OVERALL="PASS"
FAILED_GATE=""

record_gate() {
  local name="$1"
  local status="$2"
  local detail="$3"
  RESULTS+=("$name|$status|$detail")
  if [ "$status" != "PASS" ]; then
    OVERALL="FAIL"
    if [ -z "$FAILED_GATE" ]; then
      FAILED_GATE="$name"
    fi
  fi
}

write_status() {
  local summary="$1"
  python3 - "$GATE_JSON" "$OVERALL" "$summary" "${RESULTS[@]}" << 'PY'
import datetime, json, sys
out_path, overall, summary = sys.argv[1], sys.argv[2], sys.argv[3]
gates = []
for row in sys.argv[4:]:
    parts = row.split("|", 2)
    gates.append({"name": parts[0], "status": parts[1], "detail": parts[2] if len(parts) > 2 else ""})
payload = {
    "status": overall,
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "summary": summary,
    "gates": gates,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, indent=2)
PY
}

echo "============================================================"
echo " macOS Personal Software Factory — Running Deterministic Gates"
echo " Workspace: $ROOT_DIR"
echo "============================================================"

# Gate 1: Static Security & Hygiene Audit
echo ""
echo ">>> [Gate 1/6] Static Security & Hygiene Audit"
if python3 scripts/check-hygiene.py "$ROOT_DIR"; then
  record_gate "hygiene" "PASS" "0 static/security hygiene violations"
else
  record_gate "hygiene" "FAIL" "Static/security hygiene violations found"
  write_status "Failed at Gate 1 (hygiene)"
  exit 1
fi

# Gate 2: SwiftLint (--strict)
echo ""
echo ">>> [Gate 2/6] SwiftLint (--strict)"
if command -v swiftlint >/dev/null 2>&1 && [ -f .swiftlint.yml ]; then
  if swiftlint lint --strict --config .swiftlint.yml; then
    record_gate "swiftlint" "PASS" "SwiftLint strict mode passed"
  else
    record_gate "swiftlint" "FAIL" "SwiftLint strict warnings/errors"
    write_status "Failed at Gate 2 (swiftlint)"
    exit 1
  fi
else
  record_gate "swiftlint" "SKIP" "swiftlint or .swiftlint.yml not present"
fi

# Gate 3: Swift 6 Strict Build (-warnings-as-errors)
echo ""
echo ">>> [Gate 3/6] Swift 6 Strict Build (-warnings-as-errors)"
if [ -f Package.swift ]; then
  if CLANG_MODULE_CACHE_PATH="$CACHE_DIR/clang" \
     SWIFTPM_MODULECACHE_OVERRIDE="$CACHE_DIR/swiftpm" \
     swift build --disable-sandbox --scratch-path .build -Xswiftc -warnings-as-errors; then
    record_gate "swift_build" "PASS" "Zero warnings in Swift 6 strict mode"
  else
    record_gate "swift_build" "FAIL" "Swift build failed"
    write_status "Failed at Gate 3 (swift_build)"
    exit 1
  fi
else
  record_gate "swift_build" "SKIP" "No Package.swift"
fi

# Gate 4: Unit & Integration Tests
echo ""
echo ">>> [Gate 4/6] Unit & Integration Tests (swift test)"
if [ -f Package.swift ]; then
  if CLANG_MODULE_CACHE_PATH="$CACHE_DIR/clang" \
     SWIFTPM_MODULECACHE_OVERRIDE="$CACHE_DIR/swiftpm" \
     swift test --disable-sandbox --scratch-path .build; then
    record_gate "swift_test" "PASS" "All unit & integration tests passed"
  else
    record_gate "swift_test" "FAIL" "Unit/integration tests failed"
    write_status "Failed at Gate 4 (swift_test)"
    exit 1
  fi
else
  record_gate "swift_test" "SKIP" "No Package.swift"
fi

# Gate 5: Behavioral Evals
echo ""
echo ">>> [Gate 5/6] Behavioral Evals (scripts/run-evals.sh)"
if [ -x scripts/run-evals.sh ]; then
  if scripts/run-evals.sh; then
    record_gate "evals" "PASS" "All behavioral scenario evals passed"
  else
    record_gate "evals" "FAIL" "One or more behavioral evals failed"
    write_status "Failed at Gate 5 (evals)"
    exit 1
  fi
else
  record_gate "evals" "SKIP" "No executable scripts/run-evals.sh"
fi

# Gate 6: Xcode App Bundle & Release Preflight
echo ""
echo ">>> [Gate 6/6] App Bundle Build & Release Preflight"
if [ -x scripts/release-preflight.sh ]; then
  if scripts/release-preflight.sh; then
    record_gate "release_preflight" "PASS" "App bundle & release preflight passed"
  else
    record_gate "release_preflight" "FAIL" "App bundle or release preflight failed"
    write_status "Failed at Gate 6 (release_preflight)"
    exit 1
  fi
else
  record_gate "release_preflight" "SKIP" "No executable scripts/release-preflight.sh"
fi

write_status "All deterministic gates passed"
echo ""
echo "============================================================"
echo " ALL FACTORY GATES PASSED"
echo " Status written to: $GATE_JSON"
echo "============================================================"
