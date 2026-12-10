#!/usr/bin/env python3
"""All-in-One Local MCP Auth Sandbox Server for MCP Rig Playground.

Zero external dependencies (Python 3 stdlib only). Binds strictly to 127.0.0.1
and exposes 6 live Streamable HTTP MCP endpoints covering every Playground auth mode:

  1. /mcp/bearer        - Bearer Token (static token OR signed JWT)
  2. /mcp/apikey        - API Key Header (X-API-Key)
  3. /mcp/basic         - HTTP Basic Auth
  4. /mcp/oauth-pkce    - Full OAuth 2.1 Authorization Code + PKCE (S256)
                          (RFC 9728, RFC 8414, RFC 7591 DCR, browser consent, RFC 8707)
  5. /mcp/oauth-m2m     - OAuth 2.1 Client Credentials (Machine-to-Machine)
  6. /mcp/oauth-bad-aud - Deliberate misconfiguration (trailing-slash + wrong JWT `aud`)

Usage:
  python3 scripts/auth-sandbox-server.py
  python3 scripts/auth-sandbox-server.py --port 8787
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import html
import json
import os
import secrets
import sys
import threading
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlparse

STATIC_BEARER_TOKEN = "mcprig-bearer-token"
API_KEY_HEADER = "X-API-Key"
API_KEY_VALUE = "mcprig-test-key"
BASIC_USER = "admin"
BASIC_PASS = "secret"
PKCE_STATIC_CLIENT_ID = "mcprig-pkce-client"
M2M_CLIENTS = {
    "mcprig-m2m-client": "mcprig-m2m-secret",
    "mcprig-special-client": "sec+ret&with=chars",
}
PROTOCOL_VERSION = "2025-03-26"


def b64url_encode(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def b64url_decode(text: str) -> bytes:
    pad = "=" * ((4 - len(text) % 4) % 4)
    return base64.urlsafe_b64decode(text + pad)


def is_loopback_redirect(uri: str) -> bool:
    parsed = urlparse(uri)
    return parsed.scheme == "http" and parsed.hostname in ("127.0.0.1", "localhost")


class SandboxState:
    def __init__(self, base_url: str) -> None:
        self.base_url = base_url.rstrip("/")
        self.hmac_key = secrets.token_bytes(32)
        self.lock = threading.Lock()
        self.registered_clients: dict[str, dict] = {
            PKCE_STATIC_CLIENT_ID: {
                "client_id": PKCE_STATIC_CLIENT_ID,
                "client_name": "MCP Rig Static Test Client",
                "redirect_uris": [],
                "token_endpoint_auth_method": "none",
            }
        }
        self.auth_codes: dict[str, dict] = {}
        self.sample_bearer_jwt = self.mint_jwt(
            subject="sandbox-bearer-user",
            audience=f"{self.base_url}/mcp/bearer",
            scope="mcp:tools mcp:read",
            client_id="static-bearer",
            grant_type="bearer",
            ttl_seconds=86400,
        )

    def mint_jwt(
        self,
        *,
        subject: str,
        audience: str,
        scope: str,
        client_id: str,
        grant_type: str,
        ttl_seconds: int = 3600,
    ) -> str:
        now = int(time.time())
        header = {"alg": "HS256", "typ": "JWT"}
        payload = {
            "iss": self.base_url,
            "sub": subject,
            "aud": audience,
            "scope": scope,
            "client_id": client_id,
            "grant_type": grant_type,
            "iat": now,
            "exp": now + ttl_seconds,
            "jti": secrets.token_hex(8),
        }
        h_part = b64url_encode(json.dumps(header, separators=(",", ":")).encode("utf-8"))
        p_part = b64url_encode(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
        signing_input = f"{h_part}.{p_part}".encode("ascii")
        sig = hmac.new(self.hmac_key, signing_input, hashlib.sha256).digest()
        return f"{h_part}.{p_part}.{b64url_encode(sig)}"

    def verify_jwt(self, token: str, *, allow_expired: bool = False) -> tuple[dict | None, str | None]:
        parts = token.split(".")
        if len(parts) != 3:
            return None, "Token is not a valid 3-part JWT."
        signing_input = f"{parts[0]}.{parts[1]}".encode("ascii")
        expected_sig = hmac.new(self.hmac_key, signing_input, hashlib.sha256).digest()
        try:
            actual_sig = b64url_decode(parts[2])
            payload = json.loads(b64url_decode(parts[1]).decode("utf-8"))
        except Exception:
            return None, "Malformed JWT encoding."
        if not hmac.compare_digest(expected_sig, actual_sig):
            return None, "Invalid JWT signature (issued by a different sandbox session?)."
        exp = payload.get("exp")
        if not allow_expired and isinstance(exp, (int, float)) and exp < time.time():
            return None, "Access token is expired."
        return payload, None

    def register_client(self, body: dict) -> tuple[dict | None, str | None]:
        redirect_uris = body.get("redirect_uris")
        if not isinstance(redirect_uris, list) or not redirect_uris:
            return None, "redirect_uris must be a non-empty list."
        for uri in redirect_uris:
            if not isinstance(uri, str) or not is_loopback_redirect(uri):
                return None, f"Only loopback redirect_uris are permitted in sandbox (got: {uri!r})."
        client_id = f"dcr-{secrets.token_hex(6)}"
        record = {
            "client_id": client_id,
            "client_name": str(body.get("client_name") or "MCP Rig Dynamic Client"),
            "redirect_uris": redirect_uris,
            "grant_types": body.get("grant_types") or ["authorization_code", "refresh_token"],
            "response_types": body.get("response_types") or ["code"],
            "token_endpoint_auth_method": body.get("token_endpoint_auth_method") or "none",
            "client_id_issued_at": int(time.time()),
        }
        with self.lock:
            self.registered_clients[client_id] = record
        return record, None

    def issue_auth_code(
        self,
        *,
        client_id: str,
        redirect_uri: str,
        code_challenge: str,
        scope: str,
        resource: str,
        token_mode: str = "valid",
    ) -> str:
        code = f"code-{secrets.token_urlsafe(24)}"
        with self.lock:
            self.auth_codes[code] = {
                "client_id": client_id,
                "redirect_uri": redirect_uri,
                "code_challenge": code_challenge,
                "scope": scope or "mcp:tools mcp:read",
                "resource": resource,
                "token_mode": token_mode,
                "expires_at": time.time() + 180,
            }
        return code

    def consume_auth_code(self, code: str) -> dict | None:
        with self.lock:
            record = self.auth_codes.pop(code, None)
        if record and record["expires_at"] < time.time():
            return None
        return record


def build_mcp_tools() -> list[dict]:
    return [
        {
            "name": "whoami",
            "description": "Returns the authenticated principal, auth mode, headers, and decoded JWT claims.",
            "inputSchema": {"type": "object", "properties": {}, "required": []},
        },
        {
            "name": "check_scope",
            "description": "Verifies whether the current authenticated session grants a requested OAuth scope.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "required_scope": {
                        "type": "string",
                        "description": "Scope name to check, e.g. mcp:tools or mcp:admin",
                    }
                },
                "required": ["required_scope"],
            },
        },
        {
            "name": "echo",
            "description": "Echoes a message back along with the active sandbox auth mode.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "message": {"type": "string", "description": "Message to echo back"},
                },
                "required": ["message"],
            },
        },
    ]


def handle_mcp_jsonrpc(msg: dict, auth_context: dict) -> tuple[int, dict | None]:
    method = msg.get("method", "")
    req_id = msg.get("id")

    if method == "notifications/initialized" or req_id is None:
        return HTTPStatus.ACCEPTED, None

    if method == "initialize":
        result = {
            "protocolVersion": PROTOCOL_VERSION,
            "serverInfo": {
                "name": f"MCP Rig Auth Sandbox ({auth_context['auth_mode']})",
                "version": "1.0.0",
            },
            "capabilities": {"tools": {}, "resources": {}, "prompts": {}},
        }
    elif method == "ping":
        result = {}
    elif method == "tools/list":
        result = {"tools": build_mcp_tools()}
    elif method == "tools/call":
        params = msg.get("params") or {}
        tool_name = params.get("name", "")
        arguments = params.get("arguments") or {}
        if tool_name == "whoami":
            result = {
                "content": [{"type": "text", "text": json.dumps(auth_context, indent=2)}],
                "isError": False,
            }
        elif tool_name == "check_scope":
            wanted = str(arguments.get("required_scope", "")).strip()
            granted_raw = str(auth_context.get("scope", ""))
            granted = set(granted_raw.split()) if granted_raw else set()
            ok = wanted in granted
            payload = {
                "required_scope": wanted,
                "granted_scopes": sorted(granted),
                "authorized": ok,
                "auth_mode": auth_context["auth_mode"],
            }
            result = {
                "content": [{"type": "text", "text": json.dumps(payload, indent=2)}],
                "isError": not ok,
            }
        elif tool_name == "echo":
            text = str(arguments.get("message", ""))
            result = {
                "content": [{"type": "text", "text": f"[{auth_context['auth_mode']}] {text}"}],
                "isError": False,
            }
        else:
            return HTTPStatus.OK, {
                "jsonrpc": "2.0",
                "id": req_id,
                "error": {"code": -32601, "message": f"Unknown tool: {tool_name}"},
            }
    elif method == "resources/list":
        result = {
            "resources": [
                {
                    "uri": "sandbox://auth-context",
                    "name": "Active Auth Context",
                    "description": "Authenticated principal details for this MCP session.",
                    "mimeType": "application/json",
                }
            ]
        }
    elif method == "resources/read":
        result = {
            "contents": [
                {
                    "uri": "sandbox://auth-context",
                    "mimeType": "application/json",
                    "text": json.dumps(auth_context, indent=2),
                }
            ]
        }
    elif method == "prompts/list":
        result = {
            "prompts": [
                {
                    "name": "summarize_auth",
                    "description": "Summarizes how MCP Rig authenticated to this sandbox endpoint.",
                    "arguments": [],
                }
            ]
        }
    elif method == "prompts/get":
        summary = f"Authenticated via {auth_context['auth_mode']} as {auth_context['subject']}."
        result = {
            "messages": [{"role": "user", "content": {"type": "text", "text": summary}}]
        }
    else:
        return HTTPStatus.OK, {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": -32601, "message": f"Method not found: {method}"},
        }

    return HTTPStatus.OK, {"jsonrpc": "2.0", "id": req_id, "result": result}


def render_consent_page(params: dict) -> str:
    esc = html.escape
    hidden_fields = "\n".join(
        f'<input type="hidden" name="{esc(k)}" value="{esc(v)}">'
        for k, v in params.items()
    )
    return f"""<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>MCP Rig OAuth 2.1 Sandbox — Authorize</title>
  <style>
    :root {{ color-scheme: light dark; }}
    body {{
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
      max-width: 560px; margin: 48px auto; padding: 0 20px; line-height: 1.5;
    }}
    .card {{
      border: 1px solid rgba(128,128,128,.3); border-radius: 14px; padding: 24px;
      background: rgba(128,128,128,.06);
    }}
    h1 {{ font-size: 20px; margin: 0 0 8px; }}
    p.sub {{ opacity: .75; margin: 0 0 18px; font-size: 14px; }}
    dl {{ display: grid; grid-template-columns: 130px 1fr; gap: 6px 12px; font-size: 13px; }}
    dt {{ opacity: .7; font-weight: 600; }}
    dd {{ margin: 0; font-family: ui-monospace, SFMono-Regular, monospace; word-break: break-all; }}
    .actions {{ display: flex; flex-direction: column; gap: 10px; margin-top: 22px; }}
    button {{
      padding: 10px 14px; border-radius: 9px; border: 1px solid transparent;
      font-size: 14px; font-weight: 600; cursor: pointer;
    }}
    button.primary {{ background: #2563eb; color: #fff; }}
    button.warn {{ background: rgba(245,158,11,.15); border-color: rgba(245,158,11,.45); color: inherit; }}
    button.deny {{ background: rgba(239,68,68,.12); border-color: rgba(239,68,68,.35); color: inherit; }}
  </style>
</head>
<body>
  <div class="card">
    <h1>MCP Rig OAuth 2.1 Sandbox</h1>
    <p class="sub">Local test authorization server (RFC 9728 / RFC 8414 / PKCE S256).</p>
    <dl>
      <dt>Client ID</dt><dd>{esc(params["client_id"])}</dd>
      <dt>Scope</dt><dd>{esc(params["scope"] or "(default)")}</dd>
      <dt>Resource (aud)</dt><dd>{esc(params["resource"] or "(none)")}</dd>
      <dt>Redirect URI</dt><dd>{esc(params["redirect_uri"])}</dd>
      <dt>PKCE Challenge</dt><dd>{esc(params["code_challenge"][:24])}... (S256)</dd>
    </dl>
    <form method="POST" action="/authorize" class="actions">
      {hidden_fields}
      <button type="submit" name="decision" value="valid" class="primary">
        Approve &amp; Issue Valid JWT
      </button>
      <button type="submit" name="decision" value="wrong_aud" class="warn">
        Simulate Failure: Issue Wrong Audience (aud mismatch)
      </button>
      <button type="submit" name="decision" value="expired" class="warn">
        Simulate Failure: Issue Expired Token
      </button>
      <button type="submit" name="decision" value="deny" class="deny">
        Deny Access (access_denied)
      </button>
    </form>
  </div>
</body>
</html>"""


def render_home_page(state: SandboxState) -> str:
    b = html.escape(state.base_url)
    return f"""<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>MCP Rig Auth Sandbox</title>
  <style>
    :root {{ color-scheme: light dark; }}
    body {{ font-family: -apple-system, sans-serif; max-width: 760px; margin: 40px auto; padding: 0 20px; }}
    code {{ font-family: ui-monospace, monospace; background: rgba(128,128,128,.15); padding: 2px 6px; border-radius: 5px; }}
    table {{ width: 100%; border-collapse: collapse; margin-top: 16px; }}
    th, td {{ text-align: left; padding: 10px 8px; border-bottom: 1px solid rgba(128,128,128,.25); font-size: 13px; }}
  </style>
</head>
<body>
  <h1>MCP Rig Local Auth Sandbox</h1>
  <p>Paste any endpoint below into <strong>MCP Rig &rarr; Playground (HTTP)</strong> and open <strong>Auth</strong>.</p>
  <table>
    <tr><th>Auth Mode</th><th>Endpoint URL</th><th>Test Credentials</th></tr>
    <tr><td>Bearer Token</td><td><code>{b}/mcp/bearer</code></td><td><code>{STATIC_BEARER_TOKEN}</code> (or printed JWT)</td></tr>
    <tr><td>API Key Header</td><td><code>{b}/mcp/apikey</code></td><td>Header <code>{API_KEY_HEADER}</code> = <code>{API_KEY_VALUE}</code></td></tr>
    <tr><td>Basic Auth</td><td><code>{b}/mcp/basic</code></td><td><code>{BASIC_USER}</code> / <code>{BASIC_PASS}</code></td></tr>
    <tr><td>OAuth 2.1 (PKCE)</td><td><code>{b}/mcp/oauth-pkce</code></td><td>Leave Client ID blank (auto-DCR) or use <code>{PKCE_STATIC_CLIENT_ID}</code></td></tr>
    <tr><td>OAuth Client Creds</td><td><code>{b}/mcp/oauth-m2m</code></td><td><code>mcprig-m2m-client</code> / <code>mcprig-m2m-secret</code></td></tr>
    <tr><td>OAuth Misconfig</td><td><code>{b}/mcp/oauth-bad-aud</code></td><td>Triggers trailing-slash &amp; JWT <code>aud</code> mismatch warnings</td></tr>
  </table>
</body>
</html>"""


def make_handler(state: SandboxState, quiet: bool):
    class AuthSandboxHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt: str, *args) -> None:
            if not quiet:
                sys.stderr.write(f"[auth-sandbox] {self.address_string()} - {fmt % args}\n")
                sys.stderr.flush()

        def _send_json(self, status: int, obj: dict, extra_headers: dict[str, str] | None = None) -> None:
            body = json.dumps(obj, indent=2).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            if extra_headers:
                for k, v in extra_headers.items():
                    self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body)

        def _send_html(self, status: int, body_str: str) -> None:
            body = body_str.encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _send_redirect(self, location: str) -> None:
            self.send_response(HTTPStatus.FOUND)
            self.send_header("Location", location)
            self.send_header("Content-Length", "0")
            self.end_headers()

        def _read_body(self) -> bytes:
            length = int(self.headers.get("Content-Length", "0") or "0")
            return self.rfile.read(length) if length > 0 else b""

        def do_GET(self) -> None:  # noqa: N802
            parsed = urlparse(self.path)
            path = parsed.path

            if path == "/":
                self._send_html(HTTPStatus.OK, render_home_page(state))
                return

            if path == "/.well-known/oauth-protected-resource":
                self._send_prm("/mcp/oauth-pkce", scopes=["mcp:tools", "mcp:read"])
                return
            if path == "/.well-known/oauth-protected-resource/mcp/oauth-pkce":
                self._send_prm("/mcp/oauth-pkce", scopes=["mcp:tools", "mcp:read"])
                return
            if path == "/.well-known/oauth-protected-resource/mcp/oauth-m2m":
                self._send_prm("/mcp/oauth-m2m", scopes=["mcp:tools"])
                return
            if path == "/.well-known/oauth-protected-resource/mcp/oauth-bad-aud":
                # Deliberate trailing slash mismatch to test Playground's RFC 9728 linter!
                self._send_prm("/mcp/oauth-bad-aud/", scopes=["mcp:tools"])
                return

            if path in ("/.well-known/oauth-authorization-server", "/.well-known/openid-configuration"):
                self._send_json(
                    HTTPStatus.OK,
                    {
                        "issuer": state.base_url,
                        "authorization_endpoint": f"{state.base_url}/authorize",
                        "token_endpoint": f"{state.base_url}/token",
                        "registration_endpoint": f"{state.base_url}/register",
                        "response_types_supported": ["code"],
                        "grant_types_supported": ["authorization_code", "client_credentials"],
                        "code_challenge_methods_supported": ["S256"],
                        "token_endpoint_auth_methods_supported": ["none", "client_secret_post", "client_secret_basic"],
                        "scopes_supported": ["mcp:tools", "mcp:read"],
                    },
                )
                return

            if path == "/authorize":
                self._handle_authorize_get(parse_qs(parsed.query, keep_blank_values=True))
                return

            self._send_json(HTTPStatus.NOT_FOUND, {"error": "not_found", "path": path})

        def do_POST(self) -> None:  # noqa: N802
            parsed = urlparse(self.path)
            path = parsed.path

            if path == "/register":
                self._handle_register()
                return
            if path == "/authorize":
                self._handle_authorize_post()
                return
            if path == "/token":
                self._handle_token()
                return
            if path in ("/mcp/bearer", "/mcp/apikey", "/mcp/basic", "/mcp/oauth-pkce", "/mcp/oauth-m2m", "/mcp/oauth-bad-aud"):
                self._handle_mcp(path)
                return

            self._send_json(HTTPStatus.NOT_FOUND, {"error": "not_found", "path": path})

        def _send_prm(self, resource_path: str, scopes: list[str]) -> None:
            self._send_json(
                HTTPStatus.OK,
                {
                    "resource": f"{state.base_url}{resource_path}",
                    "authorization_servers": [state.base_url],
                    "scopes_supported": scopes,
                    "bearer_methods_supported": ["header"],
                },
            )

        def _handle_register(self) -> None:
            try:
                body = json.loads(self._read_body().decode("utf-8"))
            except Exception:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_client_metadata"})
                return
            record, err = state.register_client(body)
            if err or not record:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_client_metadata", "error_description": err})
                return
            self._send_json(HTTPStatus.CREATED, record)

        def _validate_authorize_params(self, raw: dict[str, list[str]]) -> tuple[dict | None, str | None]:
            def first(name: str) -> str:
                vals = raw.get(name) or [""]
                return vals[0]

            params = {
                "response_type": first("response_type"),
                "client_id": first("client_id"),
                "redirect_uri": first("redirect_uri"),
                "code_challenge": first("code_challenge"),
                "code_challenge_method": first("code_challenge_method"),
                "state": first("state"),
                "scope": first("scope"),
                "resource": first("resource"),
            }
            if params["response_type"] != "code":
                return None, "response_type must be 'code'."
            if params["code_challenge_method"] != "S256" or not params["code_challenge"]:
                return None, "OAuth 2.1 requires PKCE with code_challenge_method=S256."
            if not is_loopback_redirect(params["redirect_uri"]):
                return None, "redirect_uri must be a loopback http://127.0.0.1 or http://localhost URI."
            with state.lock:
                client = state.registered_clients.get(params["client_id"])
            if not client:
                return None, f"Unknown client_id '{params['client_id']}'. Register via /register or use '{PKCE_STATIC_CLIENT_ID}'."
            allowed_uris = client.get("redirect_uris") or []
            if allowed_uris and params["redirect_uri"] not in allowed_uris:
                return None, "redirect_uri does not match registered client redirect_uris."
            return params, None

        def _handle_authorize_get(self, qs: dict[str, list[str]]) -> None:
            params, err = self._validate_authorize_params(qs)
            if err or not params:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_request", "error_description": err})
                return
            auto = (qs.get("auto_approve") or [""])[0]
            if auto in ("1", "true", "valid", "wrong_aud", "expired"):
                mode = "valid" if auto in ("1", "true") else auto
                self._complete_authorize(params, mode)
                return
            self._send_html(HTTPStatus.OK, render_consent_page(params))

        def _handle_authorize_post(self) -> None:
            form = parse_qs(self._read_body().decode("utf-8"), keep_blank_values=True)
            params, err = self._validate_authorize_params(form)
            if err or not params:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_request", "error_description": err})
                return
            decision = (form.get("decision") or ["valid"])[0]
            self._complete_authorize(params, decision)

        def _complete_authorize(self, params: dict, decision: str) -> None:
            sep = "&" if "?" in params["redirect_uri"] else "?"
            if decision == "deny":
                query = urlencode({"error": "access_denied", "state": params["state"]})
                self._send_redirect(f"{params['redirect_uri']}{sep}{query}")
                return
            token_mode = decision
            if params["resource"].rstrip("/").endswith("/mcp/oauth-bad-aud") and token_mode == "valid":
                token_mode = "wrong_aud"
            code = state.issue_auth_code(
                client_id=params["client_id"],
                redirect_uri=params["redirect_uri"],
                code_challenge=params["code_challenge"],
                scope=params["scope"],
                resource=params["resource"],
                token_mode=token_mode,
            )
            query = urlencode({"code": code, "state": params["state"]})
            self._send_redirect(f"{params['redirect_uri']}{sep}{query}")

        def _handle_token(self) -> None:
            form = parse_qs(self._read_body().decode("utf-8"), keep_blank_values=True)

            def field(name: str) -> str:
                return (form.get(name) or [""])[0]

            grant_type = field("grant_type")
            if grant_type == "authorization_code":
                code = field("code")
                redirect_uri = field("redirect_uri")
                client_id = field("client_id")
                code_verifier = field("code_verifier")
                resource = field("resource")

                record = state.consume_auth_code(code)
                if not record:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_grant", "error_description": "Unknown, used, or expired code."})
                    return
                if record["client_id"] != client_id or record["redirect_uri"] != redirect_uri:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_grant", "error_description": "client_id or redirect_uri mismatch."})
                    return
                computed_challenge = b64url_encode(hashlib.sha256(code_verifier.encode("ascii")).digest())
                if not hmac.compare_digest(computed_challenge, record["code_challenge"]):
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_grant", "error_description": "PKCE S256 verification failed."})
                    return

                target_aud = resource or record["resource"] or f"{state.base_url}/mcp/oauth-pkce"
                ttl = 3600
                if record["token_mode"] == "wrong_aud":
                    target_aud = "https://wrong-audience.example.com/mcp"
                elif record["token_mode"] == "expired":
                    ttl = -300

                token = state.mint_jwt(
                    subject="dan@mcprig.local",
                    audience=target_aud,
                    scope=record["scope"],
                    client_id=client_id,
                    grant_type="authorization_code",
                    ttl_seconds=ttl,
                )
                self._send_json(
                    HTTPStatus.OK,
                    {
                        "access_token": token,
                        "token_type": "Bearer",
                        "expires_in": max(ttl, 0),
                        "scope": record["scope"],
                        "refresh_token": f"rt-{secrets.token_urlsafe(16)}",
                    },
                )
                return

            if grant_type == "client_credentials":
                client_id = field("client_id")
                client_secret = field("client_secret")
                auth_header = self.headers.get("Authorization", "")
                if not client_id and auth_header.startswith("Basic "):
                    try:
                        decoded = base64.b64decode(auth_header[6:].strip()).decode("utf-8")
                        client_id, client_secret = decoded.split(":", 1)
                    except Exception:
                        pass
                expected_secret = M2M_CLIENTS.get(client_id)
                if not expected_secret or not hmac.compare_digest(expected_secret, client_secret):
                    self._send_json(HTTPStatus.UNAUTHORIZED, {"error": "invalid_client", "error_description": "Invalid client_id or client_secret."})
                    return
                scope = field("scope") or "mcp:tools"
                resource = field("resource") or f"{state.base_url}/mcp/oauth-m2m"
                token = state.mint_jwt(
                    subject=f"svc:{client_id}",
                    audience=resource,
                    scope=scope,
                    client_id=client_id,
                    grant_type="client_credentials",
                    ttl_seconds=3600,
                )
                self._send_json(
                    HTTPStatus.OK,
                    {
                        "access_token": token,
                        "token_type": "Bearer",
                        "expires_in": 3600,
                        "scope": scope,
                    },
                )
                return

            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "unsupported_grant_type", "error_description": f"Unsupported grant_type: {grant_type}"})

        def _authenticate_mcp(self, path: str) -> tuple[dict | None, int, dict, dict[str, str]]:
            auth_header = self.headers.get("Authorization", "")

            if path == "/mcp/bearer":
                if not auth_header.startswith("Bearer "):
                    return (
                        None,
                        HTTPStatus.UNAUTHORIZED,
                        {"error": "missing_bearer", "hint": f"Send Authorization: Bearer {STATIC_BEARER_TOKEN}"},
                        {"WWW-Authenticate": 'Bearer realm="mcprig-sandbox"'},
                    )
                token = auth_header[7:].strip()
                if hmac.compare_digest(token, STATIC_BEARER_TOKEN):
                    return (
                        {
                            "auth_mode": "bearerToken",
                            "credential_format": "opaque",
                            "subject": "bearer-static-user",
                            "scope": "mcp:tools mcp:read",
                        },
                        HTTPStatus.OK,
                        {},
                        {},
                    )
                claims, err = state.verify_jwt(token)
                if err or not claims:
                    return (
                        None,
                        HTTPStatus.UNAUTHORIZED,
                        {"error": "invalid_token", "error_description": err or "Invalid bearer token."},
                        {"WWW-Authenticate": 'Bearer realm="mcprig-sandbox", error="invalid_token"'},
                    )
                return (
                    {
                        "auth_mode": "bearerToken",
                        "credential_format": "jwt",
                        "subject": claims.get("sub"),
                        "audience": claims.get("aud"),
                        "scope": claims.get("scope", ""),
                        "jwt_claims": claims,
                    },
                    HTTPStatus.OK,
                    {},
                    {},
                )

            if path == "/mcp/apikey":
                provided = self.headers.get(API_KEY_HEADER, "")
                if not hmac.compare_digest(provided, API_KEY_VALUE):
                    return (
                        None,
                        HTTPStatus.UNAUTHORIZED,
                        {"error": "invalid_api_key", "hint": f"Send header {API_KEY_HEADER}: {API_KEY_VALUE}"},
                        {},
                    )
                return (
                    {
                        "auth_mode": "apiKeyHeader",
                        "header_used": API_KEY_HEADER,
                        "subject": "apikey-developer",
                        "scope": "mcp:tools",
                    },
                    HTTPStatus.OK,
                    {},
                    {},
                )

            if path == "/mcp/basic":
                if not auth_header.startswith("Basic "):
                    return (
                        None,
                        HTTPStatus.UNAUTHORIZED,
                        {"error": "missing_basic_auth", "hint": f"Use username '{BASIC_USER}' and password '{BASIC_PASS}'."},
                        {"WWW-Authenticate": 'Basic realm="mcprig-sandbox"'},
                    )
                try:
                    decoded = base64.b64decode(auth_header[6:].strip()).decode("utf-8")
                    user, pw = decoded.split(":", 1)
                except Exception:
                    user, pw = "", ""
                if not (hmac.compare_digest(user, BASIC_USER) and hmac.compare_digest(pw, BASIC_PASS)):
                    return (
                        None,
                        HTTPStatus.UNAUTHORIZED,
                        {"error": "invalid_basic_credentials"},
                        {"WWW-Authenticate": 'Basic realm="mcprig-sandbox"'},
                    )
                return (
                    {
                        "auth_mode": "basicAuth",
                        "subject": user,
                        "scope": "mcp:tools mcp:read",
                    },
                    HTTPStatus.OK,
                    {},
                    {},
                )

            # OAuth 2.1 endpoints
            prm_url = f"{state.base_url}/.well-known/oauth-protected-resource{path}"
            default_scope = "mcp:tools mcp:read" if path == "/mcp/oauth-pkce" else "mcp:tools"
            challenge = f'Bearer resource_metadata="{prm_url}", scope="{default_scope}"'

            if not auth_header.startswith("Bearer "):
                return (
                    None,
                    HTTPStatus.UNAUTHORIZED,
                    {"error": "unauthorized", "error_description": "OAuth 2.1 Bearer access token required."},
                    {"WWW-Authenticate": challenge},
                )
            token = auth_header[7:].strip()
            claims, err = state.verify_jwt(token)
            if err or not claims:
                return (
                    None,
                    HTTPStatus.UNAUTHORIZED,
                    {"error": "invalid_token", "error_description": err},
                    {"WWW-Authenticate": f'{challenge}, error="invalid_token"'},
                )
            expected_grant = "client_credentials" if path == "/mcp/oauth-m2m" else "authorization_code"
            if claims.get("grant_type") != expected_grant:
                return (
                    None,
                    HTTPStatus.FORBIDDEN,
                    {"error": "wrong_grant", "error_description": f"Endpoint expects {expected_grant} token."},
                    {},
                )
            expected_resource = f"{state.base_url}{path}"
            if path != "/mcp/oauth-bad-aud" and str(claims.get("aud", "")).rstrip("/") != expected_resource.rstrip("/"):
                return (
                    None,
                    HTTPStatus.FORBIDDEN,
                    {
                        "error": "invalid_audience",
                        "error_description": f"JWT aud '{claims.get('aud')}' does not match '{expected_resource}'.",
                    },
                    {},
                )

            mode_label = {
                "/mcp/oauth-pkce": "oauth2PKCE",
                "/mcp/oauth-m2m": "oauth2ClientCredentials",
                "/mcp/oauth-bad-aud": "oauth2PKCE (simulated aud mismatch)",
            }[path]
            return (
                {
                    "auth_mode": mode_label,
                    "subject": claims.get("sub"),
                    "client_id": claims.get("client_id"),
                    "audience": claims.get("aud"),
                    "scope": claims.get("scope", ""),
                    "jwt_claims": claims,
                },
                HTTPStatus.OK,
                {},
                {},
            )

        def _handle_mcp(self, path: str) -> None:
            auth_ctx, status, err_body, extra_headers = self._authenticate_mcp(path)
            if not auth_ctx:
                self._send_json(status, err_body, extra_headers=extra_headers)
                return
            try:
                msg = json.loads(self._read_body().decode("utf-8"))
            except Exception:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_jsonrpc"})
                return

            session_id = self.headers.get("Mcp-Session-Id") or f"sandbox-{secrets.token_hex(6)}"
            resp_status, payload = handle_mcp_jsonrpc(msg, auth_ctx)
            if payload is None:
                self.send_response(resp_status)
                self.send_header("Mcp-Session-Id", session_id)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            self._send_json(resp_status, payload, extra_headers={"Mcp-Session-Id": session_id})

    return AuthSandboxHandler


def print_banner(state: SandboxState) -> None:
    b = state.base_url
    banner = f"""
╔══════════════════════════════════════════════════════════════════════════════╗
║  MCP Rig — Local Auth Sandbox Server                                         ║
║  Listening on {b:<62} ║
╚══════════════════════════════════════════════════════════════════════════════╝

Paste any URL below into MCP Rig -> Playground (HTTP) -> Auth:

  1. Bearer Token (Opaque OR JWT)
     URL:          {b}/mcp/bearer
     Opaque Token: {STATIC_BEARER_TOKEN}
     Sample JWT:   {state.sample_bearer_jwt}

  2. API Key Header
     URL:          {b}/mcp/apikey
     Header Name:  {API_KEY_HEADER}
     Header Value: {API_KEY_VALUE}

  3. HTTP Basic Auth
     URL:          {b}/mcp/basic
     Username:     {BASIC_USER}
     Password:     {BASIC_PASS}

  4. OAuth 2.1 Authorization Code + PKCE (S256)
     URL:          {b}/mcp/oauth-pkce
     Client ID:    (leave blank to test RFC 7591 DCR, or use '{PKCE_STATIC_CLIENT_ID}')
     Action:       Click "1. Inspect Discovery Metadata" or "2. Quick OAuth Login (Browser + PKCE)"
                   (Consent page also lets you simulate Wrong Audience, Expired Token, or Deny!)

  5. OAuth 2.1 Client Credentials (Machine-to-Machine)
     URL:          {b}/mcp/oauth-m2m
     Client ID:    mcprig-m2m-client
     Client Secret:mcprig-m2m-secret
     Scope:        mcp:tools

  6. Deliberate OAuth Misconfiguration (Tests Amber Warnings)
     URL:          {b}/mcp/oauth-bad-aud
     Behavior:     Triggers RFC 9728 trailing-slash warning + JWT `aud` mismatch warning

Status page: {b}/
Press Ctrl+C to stop.
"""
    print(banner, flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description="Local MCP Auth Sandbox Server for MCP Rig Playground")
    parser.add_argument("--host", default="127.0.0.1", help="Bind host (default: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=8787, help="Bind port (default: 8787; 0 for ephemeral)")
    parser.add_argument("--ready-file", default="", help="Optional file path to write bound base URL when ready")
    parser.add_argument("--quiet", action="store_true", help="Suppress banner and per-request logs")
    args = parser.parse_args()

    if args.host not in ("127.0.0.1", "localhost"):
        sys.stderr.write("Refusing to bind sandbox server to a non-loopback address.\n")
        sys.exit(2)

    ThreadingHTTPServer.allow_reuse_address = True
    # Temporary placeholder state until OS binds ephemeral port
    placeholder = SandboxState(f"http://{args.host}:{args.port}")
    server = ThreadingHTTPServer((args.host, args.port), make_handler(placeholder, args.quiet))
    bound_port = server.server_address[1]
    base_url = f"http://{args.host}:{bound_port}"
    state = SandboxState(base_url)
    server.RequestHandlerClass = make_handler(state, args.quiet)

    if args.ready_file:
        tmp = f"{args.ready_file}.tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            fh.write(json.dumps({"base_url": base_url, "sample_bearer_jwt": state.sample_bearer_jwt}))
        os.replace(tmp, args.ready_file)

    if not args.quiet:
        print_banner(state)

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
