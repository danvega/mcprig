# Contributing to MCP Rig

Thanks for your interest in contributing to **MCP Rig**! MCP Rig is free and open source for individual developers under the [GNU AGPLv3](LICENSE).

## Prerequisites

- macOS 15+ (Apple Silicon)
- Xcode 16+ / Swift 6
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- [SwiftLint](https://github.com/realm/SwiftLint) (`brew install swiftlint`)

## Local Development

```bash
# Run Swift tests (includes live loopback Playground auth tests)
swift test

# Run all 6 deterministic factory gates (hygiene, SwiftLint, strict build, tests, evals, .app preflight)
./scripts/factory-gate.sh
```

## Testing Playground Auth Flows Locally

You don't need external OAuth providers to test Playground's authentication debugger. Run the bundled zero-dependency sandbox server:

```bash
python3 scripts/auth-sandbox-server.py
```

It exposes 6 local endpoints on `http://127.0.0.1:8787` covering Bearer Token (opaque + JWT), API Key Header, Basic Auth, full OAuth 2.1 + PKCE (S256) with RFC 9728 / RFC 8414 / RFC 7591 DCR, OAuth Client Credentials, and deliberate misconfiguration warnings.

## Great Places to Contribute

- **New AI Client Config Adapters** in `Sources/MCPRigCore/Config/`
- **Verified Curated MCP Servers** in `Sources/MCPRigCore/Discover/DiscoverCatalog.swift`
- **Protocol Audit Rules** in `Sources/MCPRigCore/Inspector/MCPProtocolLinter.swift`
- **Bug fixes & macOS polish** — please run `./scripts/factory-gate.sh` before opening a PR.

## Security Policy

Please do not open public issues for security vulnerabilities (especially around Keychain injection or secret redaction). Reach out privately via [danvega.dev](https://danvega.dev) so we can coordinate a fix.
