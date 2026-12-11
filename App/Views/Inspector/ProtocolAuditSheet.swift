import MCPRigCore
import SwiftUI

struct ProtocolAuditSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let report: ProtocolAuditReport
    let serverName: String

    private var gradeColor: Color {
        switch report.score {
        case 90...100: .green
        case 75..<90: .blue
        case 60..<75: .orange
        default: .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerBanner

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !report.stdoutPollutants.isEmpty {
                        stdoutPollutantCard
                    }

                    if report.findings.isEmpty {
                        cleanPassCard
                    } else {
                        ForEach(report.findings) { finding in
                            findingCard(finding)
                        }
                    }
                }
                .padding(.trailing, 4)
            }

            Divider()

            HStack {
                Text("Protocol: \(report.protocolVersion)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Re-run Audit") {
                    Task { await appState.inspector.refreshProtocolAudit() }
                }
                .buttonStyle(.bordered)
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600, height: 480)
    }

    private var headerBanner: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10)
                .fill(gradeColor.opacity(0.15))
                .frame(width: 48, height: 48)
                .overlay {
                    Text(report.grade)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(gradeColor)
                }

            VStack(alignment: .leading, spacing: 3) {
                Text("Protocol & Schema Audit — \(serverName)")
                    .font(.title3.weight(.semibold))
                Text(
                    "\(report.toolCount) tools · ~\(TokenEstimator.formatCompact(report.totalTokens)) schema tokens · "
                        + "\(report.criticalCount) critical, \(report.warningCount) warnings"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Text("\(report.score) / 100")
                .font(.title3.monospacedDigit().weight(.bold))
                .foregroundStyle(gradeColor)
        }
    }

    private var stdoutPollutantCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                "Captured Non-JSON Lines on stdout (\(report.stdoutPollutants.count))",
                systemImage: "exclamationmark.octagon.fill"
            )
            .font(.callout.weight(.semibold))
            .foregroundStyle(.red)

            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(report.stdoutPollutants.prefix(5).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(appState.codeFontSmall)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))

            Text(
                "Tip: In Spring Boot set `spring.main.banner-mode=off` and route logs to stderr; "
                    + "in Node/Python avoid writing debug output to stdout."
            )
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color.red.opacity(0.3), lineWidth: 1)
        )
    }

    private var cleanPassCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.title2)
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("All Protocol & Schema Checks Passed")
                    .font(.headline)
                Text("Zero stdout pollution, clean tool descriptions, documented parameters, and healthy context token budget.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
    }

    private func findingCard(_ finding: ProtocolAuditFinding) -> some View {
        let tint: Color = switch finding.severity {
        case .critical: .red
        case .warning: .orange
        case .info: .blue
        }
        let icon = switch finding.severity {
        case .critical: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }

        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(finding.title)
                    .font(.callout.weight(.semibold))
                Text(finding.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text(finding.remediation)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.85))
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
    }
}
