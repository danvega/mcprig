# Releasing MCP Rig

MCP Rig uses GitHub Actions (`.github/workflows/release.yml`) to build, Developer ID–sign, Apple-notarize, Sparkle-sign, and publish macOS releases automatically whenever a `v*` tag is pushed.

## One-Time Setup

### 1. Generate a Sparkle Ed25519 Keypair (for Automatic Updates)

Run Sparkle's bundled `generate_keys` once on your Mac (after at least one `./scripts/factory-gate.sh` run has fetched Sparkle):

```bash
.factory/derived-data/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account mcprig
```

1. Copy the printed **public key** (`SUPublicEDKey`) into `SPARKLE_PUBLIC_ED_KEY` in `project.yml` and commit it. *(Never rotate this key after v1.0.0 — installed copies trust only it.)*
2. Export the **private key** to save as a GitHub Actions secret (`SPARKLE_ED_PRIVATE_KEY`):
   ```bash
   .factory/derived-data/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account mcprig -x /dev/stdout
   ```

### 2. Configure GitHub Actions Secrets (`danvega/mcprig → Settings → Secrets → Actions`)

These match the exact secret names used in your other macOS projects:

| Secret | Description |
| :--- | :--- |
| `MACOS_CERTIFICATE_P12` | Base64-encoded Developer ID Application `.p12` certificate (`base64 -i cert.p12 \| pbcopy`) |
| `MACOS_CERTIFICATE_PASSWORD` | Password protecting the `.p12` file |
| `APPLE_API_KEY_P8` | Contents of your App Store Connect API `.p8` key (with Notary permission) |
| `APPLE_API_KEY_ID` | 10-character Key ID for the `.p8` key |
| `APPLE_API_ISSUER_ID` | App Store Connect Issuer UUID |
| `SPARKLE_ED_PRIVATE_KEY` | Base64 Ed25519 private key exported by `generate_keys` |
| `DEVELOPMENT_TEAM` *(optional)* | Apple Team ID (defaults to `A88X5P9AAX`) |

### 3. Wire `getmcprig.com/appcast.xml` to Auto-Serve Latest Releases

Once `v1.0.0` is published on GitHub Releases, add this proxy redirect to `mcprig-site/netlify.toml` so Sparkle automatically picks up every future release with zero manual deploys:

```toml
[[redirects]]
  from = "/appcast.xml"
  to = "https://github.com/danvega/mcprig/releases/latest/download/appcast.xml"
  status = 200
  force = true
```

## Cutting a Release

1. Update `MARKETING_VERSION` in `project.yml` (e.g. `"1.0.0"` → `"1.1.0"`).
2. Commit and push `main` (verify CI passes).
3. Tag and push:
   ```bash
   git tag v1.0.0
   git push origin v1.0.0
   ```
4. GitHub Actions builds, signs, notarizes, staples, Sparkle-signs, and publishes `MCPRig-1.0.0-arm64.dmg`, `MCPRig-1.0.0-arm64.dmg.sha256`, and `appcast.xml` to **GitHub Releases**.
