import Foundation
import SwitchboardCore

extension AppState {
    public var filteredProfiles: [ServerProfile] {
        guard !searchText.isEmpty else { return profiles }
        let query = searchText.lowercased()
        return profiles.filter { profile in
            profile.name.lowercased().contains(query) ||
                profile.summary.lowercased().contains(query) ||
                profile.enabledServerNames.contains { $0.lowercased().contains(query) }
        }
    }

    public var filteredExposedSecrets: [SecretFinding] { filterFindings(exposedSecrets) }
    public var filteredSecuredSecrets: [SecretFinding] { filterFindings(securedSecrets) }

    public var filteredBackups: [ConfigBackup] {
        guard !searchText.isEmpty else { return backups }
        let query = searchText.lowercased()
        return backups.filter { backup in
            backup.client.displayName.lowercased().contains(query) ||
                backup.reason.lowercased().contains(query) ||
                backup.originalPath.lowercased().contains(query)
        }
    }

    public var filteredTraffic: [TrafficEvent] {
        trafficEvents.filter { event in
            if trafficErrorsOnly && !event.isError { return false }
            if trafficServerFilter != "All" && event.serverName != trafficServerFilter { return false }
            guard !searchText.isEmpty else { return true }
            let query = searchText.lowercased()
            return event.serverName.lowercased().contains(query) ||
                event.method.lowercased().contains(query) ||
                event.redactedPayload.lowercased().contains(query)
        }
    }

    private func filterFindings(_ list: [SecretFinding]) -> [SecretFinding] {
        guard !searchText.isEmpty else { return list }
        let query = searchText.lowercased()
        return list.filter { finding in
            finding.key.lowercased().contains(query) ||
                finding.serverName.lowercased().contains(query) ||
                finding.client.displayName.lowercased().contains(query) ||
                finding.reason.lowercased().contains(query)
        }
    }
}
