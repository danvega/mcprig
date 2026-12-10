import AppKit
import MCPRigCore
import SwiftUI

/// Explains why plaintext MCP config secrets are dangerous and summarizes how to remediate each type.
struct SecretsRiskExplainerCard: View {
    let exposedCount: Int
    let hasStdioExposed: Bool
    let hasHTTPExposed: Bool
    let hasArgExposed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .font(.title3)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        exposedCount == 1
                            ? "Why 1 Plaintext Secret on Disk Is Risky"
                            : "Why \(exposedCount) Plaintext Secrets on Disk Are Risky"
                    )
                    .font(.headline)
                    Text("AI clients store MCP credentials in plain text dotfiles across your home directory.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                riskTile(
                    symbol: "terminal.fill",
                    tint: .red,
                    title: "Readable by Any Script",
                    detail: "Any npm/pip postinstall hook or untrusted tool can silently read " +
                        "~/.claude.json or ~/.codex/config.toml."
                )
                riskTile(
                    symbol: "externaldrive.badge.exclamationmark",
                    tint: .orange,
                    title: "Leaks via Sync & Screen-Share",
                    detail: "Raw keys accidentally slip into dotfiles Git repos, Time Machine backups, logs, and recordings."
                )
                riskTile(
                    symbol: "eye.trianglebadge.exclamationmark",
                    tint: .purple,
                    title: "Broad Blast Radius",
                    detail: "Long-lived Bearer tokens and API keys rarely prompt for confirmation " +
                        "before modifying production data."
                )
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("RECOMMENDED FIXES")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if hasStdioExposed {
                    fixRow(
                        badge: "STDIO ENV",
                        tint: .green,
                        text: "Click 'Preview & Move' to store the secret in macOS Keychain " +
                            "and inject it strictly in memory via mcprig-proxy."
                    )
                }
                if hasHTTPExposed {
                    fixRow(
                        badge: "HTTP HEADER",
                        tint: .blue,
                        text: "Replace hardcoded Bearer/API-Key headers with an env-var placeholder " +
                            "(e.g. Bearer ${API_TOKEN}), switch to OAuth 2.1, and rotate the exposed token."
                    )
                }
                if hasArgExposed {
                    fixRow(
                        badge: "CLI ARG",
                        tint: .orange,
                        text: "CLI flags are visible to every local process in `ps aux`. " +
                            "Move the credential to an environment variable, then migrate it into Keychain."
                    )
                }
            }
        }
        .padding(16)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
        )
    }

    private func riskTile(symbol: String, tint: Color, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                    .font(.callout)
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator.opacity(0.45), lineWidth: 1))
    }

    private func fixRow(badge: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(badge)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Interactive remediation guide sheet for exposed HTTP header or CLI argument secrets.
struct SecretRemediationSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let finding: SecretFinding

    private var envVarName: String {
        let serverPart = finding.serverName
            .uppercased()
            .map { ($0.isLetter || $0.isNumber) ? $0 : "_" }
        let keyPart = finding.key
            .uppercased()
            .replacingOccurrences(of: "AUTHORIZATION", with: "TOKEN")
            .map { ($0.isLetter || $0.isNumber) ? $0 : "_" }
        return "\(String(serverPart))_\(String(keyPart))"
    }

    private var configPath: String {
        appState.snapshots.first { $0.client == finding.client }?.configURL.path ?? "Client config file"
    }

    private var safeSnippet: String {
        if finding.client == .codex {
            if finding.key.lowercased() == "authorization" {
                return """
                # In ~/.codex/config.toml under [mcp_servers.\(finding.serverName)]
                bearer_token_env_var = "\(envVarName)"
                """
            }
            return """
            # In ~/.codex/config.toml under [mcp_servers.\(finding.serverName)]
            env_http_headers = { "\(finding.key)" = "\(envVarName)" }
            """
        }
        if finding.key.lowercased() == "authorization" {
            return """
            "headers": {
              "Authorization": "Bearer ${\(envVarName)}"
            }
            """
        }
        return """
        "headers": {
          "\(finding.key)": "${\(envVarName)}"
        }
        """
    }

    private var keychainExportCommand: String {
        let service = "dev.danvega.mcprig.env"
        return """
        # 1. Store once in macOS Keychain:
        security add-generic-password -U -a "\(envVarName)" -s "\(service)" -w "<NEW_ROTATED_SECRET>"

        # 2. Load into your ~/.zshrc without putting the secret in plaintext:
        export \(envVarName)="$(security find-generic-password -a "\(envVarName)" -s "\(service)" -w)"
        """
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "key.radiowaves.forward.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("How to Secure '\(finding.key)'")
                            .font(.headline)
                        Text("\(finding.serverName) • \(finding.client.displayName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("EXPOSED FILE ON DISK")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(configPath)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("STEP 1 — REPLACE PLAINTEXT WITH AN ENV REFERENCE")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(
                        "HTTP clients read headers before sending requests, so replace the hardcoded token with an " +
                        "environment-variable reference (or switch the server to OAuth 2.1)."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    codeBox(safeSnippet, copyLabel: "config snippet")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("STEP 2 — STORE IN MACOS KEYCHAIN & ROTATE THE OLD TOKEN")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(
                        "Generate a fresh token at your provider, store it in macOS Keychain, and revoke the exposed key."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    codeBox(keychainExportCommand, copyLabel: "Keychain shell snippet")
                }
            }
            .padding(20)

            Divider()

            HStack {
                Button("Reveal Config in Finder") {
                    if let url = appState.snapshots.first(where: { $0.client == finding.client })?.configURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 580)
    }

    private func codeBox(_ code: String, copyLabel: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(code)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                appState.copyTransient(code, label: copyLabel)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Copy \(copyLabel)")
        }
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }
}
