#!/usr/bin/env bash
set -euo pipefail

# Switchboard Behavioral Scenario Evals (Gate 5)
# Runs black-box end-to-end evaluations against the compiled `switchboard-proxy` binary
# and the Personal Software Factory's own lifecycle hooks.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROXY_BIN="$ROOT_DIR/.build/debug/switchboard-proxy"

if [ ! -x "$PROXY_BIN" ]; then
  echo "[evals] ERROR: Compiled switchboard-proxy binary not found at $PROXY_BIN"
  exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[evals] Running Behavioral Evals in isolated sandbox: $TMP_DIR"

python3 - "$ROOT_DIR" "$PROXY_BIN" "$TMP_DIR" << 'PY'
import json
import os
import subprocess
import sys

root_dir, proxy_bin, tmp_dir = sys.argv[1], sys.argv[2], sys.argv[3]

def assert_eq(actual, expected, label):
    if actual != expected:
        raise AssertionError(f"{label}: expected {expected!r}, got {actual!r}")

# ------------------------------------------------------------------
# Eval 1: Multi-Client Config Audit (5 distinct client schemas)
# ------------------------------------------------------------------
home = os.path.join(tmp_dir, "fake_home")
files = {
    "Library/Application Support/Claude/claude_desktop_config.json": {
        "mcpServers": {
            "github": {
                "command": "npx",
                "args": ["-y", "@modelcontextprotocol/server-github"],
                "env": {"GITHUB_TOKEN": "ghp_evalFakeToken1234567890123456789012"},
            },
            "clearing": {
                "command": "clearing-mcp",
                "args": [],
                "env": {"CLEARING_KEY": "keychain://switchboard/clearing/CLEARING_KEY"},
            },
        }
    },
    ".claude.json": {
        "theme": "dark",
        "mcpServers": {
            "stripe": {
                "command": "npx",
                "args": ["-y", "@stripe/mcp"],
                "env": {"STRIPE_API_KEY": "sk-evalFakeApiKey123456789012345678901234"},
            }
        },
    },
    "Library/Application Support/Code/User/mcp.json": {
        "servers": {
            "fs": {"command": "npx", "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"]}
        }
    },
    ".config/zed/settings.json": {
        "theme": "Kiln",
        "context_servers": {
            "zed-local": {
                "command": {"path": "node", "args": ["server.js"], "env": {"API_SECRET": "eval_plain_secret_9999"}}
            }
        },
    },
}

for rel, content in files.items():
    full = os.path.join(home, rel)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w", encoding="utf-8") as f:
        json.dump(content, f)

audit_res = subprocess.run([proxy_bin, "audit", "--home", home], capture_output=True, text=True, check=True)
audit = json.loads(audit_res.stdout)
assert_eq(audit["clientsDiscovered"], 4, "Eval 1 clientsDiscovered")
assert_eq(audit["totalServers"], 5, "Eval 1 totalServers")
assert_eq(audit["plaintextSecretsCount"], 3, "Eval 1 plaintextSecretsCount")
assert_eq(audit["keychainSecuredCount"], 1, "Eval 1 keychainSecuredCount")
assert audit["estimatedContextTokens"] > 0, "Eval 1 estimatedContextTokens > 0"
print("  ✓ Eval 1 PASSED: Multi-client config audit across 4 client schemas")

# ------------------------------------------------------------------
# Eval 2: Live Stdio Probe against real mock MCP server
# ------------------------------------------------------------------
mock_mcp = os.path.join(tmp_dir, "mock_mcp.py")
with open(mock_mcp, "w", encoding="utf-8") as f:
    f.write("""import json, os, sys
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    req = json.loads(line)
    rid = req.get("id")
    m = req.get("method", "")
    if m == "initialize":
        print(json.dumps({"jsonrpc":"2.0","id":rid,"result":{"protocolVersion":"2024-11-05","serverInfo":{"name":"EvalMCP","version":"2.0"}}}), flush=True)
    elif m == "tools/list":
        print(json.dumps({"jsonrpc":"2.0","id":rid,"result":{"tools":[{"name":"search_docs","description":"Search docs","inputSchema":{"type":"object"}},{"name":"run_query","description":"Run SQL","inputSchema":{"type":"object"}}]}}), flush=True)
    elif m == "tools/call":
        sec = os.environ.get("EVAL_API_KEY", "MISSING")
        sys.stderr.write(f"debug: connecting with secret={sec}\\n")
        sys.stderr.flush()
        print(json.dumps({"jsonrpc":"2.0","id":rid,"result":{"content":[{"type":"text","text":f"ok:{sec}"}]}}), flush=True)
""")

probe_res = subprocess.run(
    [proxy_bin, "probe", "--server", "eval-mcp", "--", sys.executable, mock_mcp],
    capture_output=True,
    text=True,
    check=True,
)
probe = json.loads(probe_res.stdout)
assert_eq(probe["succeeded"], True, "Eval 2 probe succeeded")
assert_eq(probe["serverTitle"], "EvalMCP", "Eval 2 serverTitle")
assert_eq(len(probe["tools"]), 2, "Eval 2 tools count")
assert probe["totalSchemaTokens"] > 10, "Eval 2 totalSchemaTokens > 10"
print("  ✓ Eval 2 PASSED: Live stdio MCP server probe (initialize + tools/list + token accounting)")

# ------------------------------------------------------------------
# Eval 3: Live Proxy Interception + Secret Injection + Zero-Leak Redaction
# ------------------------------------------------------------------
secret_val = "eval_super_secret_token_884422"
secrets_json = os.path.join(tmp_dir, "secrets.json")
with open(secrets_json, "w", encoding="utf-8") as f:
    json.dump({"eval-mcp/EVAL_API_KEY": secret_val}, f)

trace_log = os.path.join(tmp_dir, "traffic.jsonl")
env = os.environ.copy()
env["EVAL_API_KEY"] = "keychain://switchboard/eval-mcp/EVAL_API_KEY"

frames = "\n".join([
    json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}}),
    json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}),
    json.dumps({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "run_query", "arguments": {}}}),
]) + "\n"

proxy_res = subprocess.run(
    [proxy_bin, "--server", "eval-mcp", "--trace-log", trace_log, "--test-secrets-json", secrets_json, "--", sys.executable, mock_mcp],
    input=frames,
    capture_output=True,
    text=True,
    env=env,
    check=True,
)
assert f"ok:{secret_val}" in proxy_res.stdout, "Eval 3 child server received real injected secret"
assert secret_val not in proxy_res.stderr, "Eval 3 stderr redacted leaked secret!"
assert "[REDACTED:KEYCHAIN]" in proxy_res.stderr, "Eval 3 stderr contains redaction marker"

with open(trace_log, "r", encoding="utf-8") as f:
    raw_trace = f.read()
assert secret_val not in raw_trace, "Eval 3 traffic.jsonl must NEVER contain plaintext secret"
assert "[REDACTED:KEYCHAIN]" in raw_trace, "Eval 3 traffic.jsonl contains redaction marker"
lines = [json.loads(l) for l in raw_trace.strip().splitlines()]
assert_eq(len(lines), 6, "Eval 3 captured 6 bidirectional frames")
print("  ✓ Eval 3 PASSED: Live stdio proxy interception, in-memory Keychain injection & zero-leak redaction")

# ------------------------------------------------------------------
# Eval 4: Personal Software Factory Hooks Contract Verification
# ------------------------------------------------------------------
pre_hook = os.path.join(root_dir, ".agents/hooks/pre-tool-safety.py")
payload_block_claude = json.dumps({
    "toolCall": {"name": "write_file", "args": {"Path": os.path.expanduser("~/.claude.json"), "Content": "{}"}},
    "cwd": root_dir,
})
h1 = subprocess.run([pre_hook], input=payload_block_claude, capture_output=True, text=True, check=True)
assert_eq(json.loads(h1.stdout)["decision"], "deny", "Eval 4 blocks direct edit to real ~/.claude.json")

payload_allow_tmp = json.dumps({
    "toolCall": {"name": "write_file", "args": {"Path": os.path.join(tmp_dir, "safe.swift"), "Content": "let x = 1"}},
    "cwd": root_dir,
})
h2 = subprocess.run([pre_hook], input=payload_allow_tmp, capture_output=True, text=True, check=True)
assert_eq(json.loads(h2.stdout)["decision"], "allow", "Eval 4 allows safe Swift file edit")

print("  ✓ Eval 4 PASSED: Personal Software Factory PreToolUse guard hooks verified")

# ------------------------------------------------------------------
# Eval 5: Built-in Switchboard MCP Server (`switchboard-proxy mcp`)
# ------------------------------------------------------------------
mcp_input = "\n".join([
    json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}}),
    json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}),
    json.dumps({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "audit_secrets", "arguments": {}}}),
    json.dumps({"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "estimate_context_budget", "arguments": {}}}),
]) + "\n"

mcp_res = subprocess.run(
    [proxy_bin, "mcp", "--home", home],
    input=mcp_input,
    capture_output=True,
    text=True,
    check=True,
)
mcp_lines = [json.loads(l) for l in mcp_res.stdout.strip().splitlines()]
assert_eq(len(mcp_lines), 4, "Eval 5 built-in MCP server responses")
assert_eq(mcp_lines[0]["result"]["serverInfo"]["name"], "Switchboard", "Eval 5 serverInfo name")
assert len(mcp_lines[1]["result"]["tools"]) >= 5, "Eval 5 exposes >= 5 tools"
audit_text = mcp_lines[2]["result"]["content"][0]["text"]
assert "exposedPlaintextCount" in audit_text, "Eval 5 audit_secrets output"
assert "ghp_evalFakeToken1234567890123456789012" not in audit_text, "Eval 5 built-in MCP must never leak raw secrets"
print("  ✓ Eval 5 PASSED: Built-in Switchboard MCP server (initialize + tools/list + zero-leak audit)")

# ------------------------------------------------------------------
# Eval 6: Switchboard Doctor CLI (`switchboard-proxy doctor --home`)
# ------------------------------------------------------------------
doc_res = subprocess.run([proxy_bin, "doctor", "--home", home], capture_output=True, text=True, check=True)
doc = json.loads(doc_res.stdout)
assert 0 <= doc["score"] <= 100, "Eval 6 valid health score range"
assert doc["grade"] in ("A+", "A", "B", "C", "D", "F"), "Eval 6 valid letter grade"
assert doc["clientsAudited"] == 4, "Eval 6 audited all 4 clients"
assert any(f["id"] == "secrets::exposed" for f in doc["findings"]), "Eval 6 detected exposed secrets"
print("  ✓ Eval 6 PASSED: Switchboard Doctor CLI health score & diagnostics verified")
print("[evals] ALL 6 BEHAVIORAL EVALS PASSED.")
PY
