import SwitchboardCore
import SwiftUI

struct DoctorHealthCard: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let report = appState.doctorReport
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                gradeBadge(grade: report.grade, score: report.score)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Switchboard Doctor — MCP Health Score")
                        .font(.headline)
                    Text(summaryLine(for: report))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(report.score) / 100")
                    .font(.title3.monospacedDigit().weight(.bold))
                    .foregroundStyle(gradeColor(for: report.score))
            }

            if report.findings.isEmpty {
                Label(
                    "All clear — zero exposed secrets, zero syntax errors, zero cross-client drift.",
                    systemImage: "checkmark.seal.fill"
                )
                .font(.callout)
                .foregroundStyle(.green)
            } else {
                VStack(spacing: 6) {
                    ForEach(report.findings.prefix(5)) { finding in
                        findingRow(finding)
                    }
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(gradeColor(for: report.score).opacity(0.3), lineWidth: 1)
        )
    }

    private func gradeBadge(grade: String, score: Int) -> some View {
        Text(grade)
            .font(.system(size: 18, weight: .bold, design: .rounded))
            .frame(width: 40, height: 40)
            .background(gradeColor(for: score).opacity(0.18), in: RoundedRectangle(cornerRadius: 9))
            .foregroundStyle(gradeColor(for: score))
            .accessibilityLabel("Health grade \(grade), \(score) out of 100")
    }

    private func findingRow(_ finding: DoctorFinding) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon(for: finding.severity))
                .foregroundStyle(color(for: finding.severity))
                .frame(width: 16)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(finding.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(finding.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            if finding.actionHint != .none {
                Button(actionTitle(for: finding.actionHint)) {
                    runAction(for: finding)
                }
                .controlSize(.small)
                .accessibilityIdentifier("doctor.action.\(finding.id)")
            }
        }
        .padding(8)
        .background(.background, in: RoundedRectangle(cornerRadius: 7))
    }

    private func summaryLine(for report: DoctorReport) -> String {
        let crit = report.criticalCount
        let warn = report.warningCount
        if crit == 0 && warn == 0 {
            return "Audited \(report.clientsAudited) clients & \(report.serversAudited) servers — healthy setup."
        }
        let warnWord = warn == 1 ? "warning" : "warnings"
        return "\(crit) critical • \(warn) \(warnWord) across \(report.clientsAudited) clients & \(report.serversAudited) servers."
    }

    private func gradeColor(for score: Int) -> Color {
        switch score {
        case 90...100: .green
        case 75..<90: .teal
        case 55..<75: .orange
        default: .red
        }
    }

    private func icon(for severity: DoctorSeverity) -> String {
        switch severity {
        case .critical: "exclamationmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }
    }

    private func color(for severity: DoctorSeverity) -> Color {
        switch severity {
        case .critical: .red
        case .warning: .orange
        case .info: .blue
        }
    }

    private func actionTitle(for hint: DoctorActionHint) -> String {
        switch hint {
        case .reviewSecrets: "Open Vault"
        case .inspectClient: "Inspect"
        case .openProfiles: "Profiles"
        case .openSettings: "Settings"
        case .none: ""
        }
    }

    private func runAction(for finding: DoctorFinding) {
        switch finding.actionHint {
        case .reviewSecrets:
            appState.selectedSection = .secrets
        case .inspectClient:
            appState.selectedClientFilter = finding.client
            if let name = finding.serverName,
               let match = appState.allServers.first(where: {
                   $0.name == name && (finding.client == nil || $0.client == finding.client)
               }) {
                appState.selectedServerID = match.id
            }
            appState.selectedSection = .servers
        case .openProfiles:
            appState.selectedSection = .profiles
        case .openSettings:
            openSettings()
        case .none:
            break
        }
    }
}
