import AppKit
import Foundation
import SwiftUI

public enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    public var subtitle: String {
        switch self {
        case .system: "Automatically matches your macOS System Settings appearance."
        case .light: "Always use Light appearance across all MCP Rig windows."
        case .dark: "Always use Dark appearance across all MCP Rig windows."
        }
    }
}

public enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case servers
    case discover
    case inspector
    case profiles
    case secrets
    case traffic
    case processes
    case backups

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .servers: "Clients & Servers"
        case .discover: "Discover"
        case .inspector: "Playground"
        case .profiles: "Profiles"
        case .secrets: "Secrets Vault"
        case .traffic: "Live Traffic"
        case .processes: "Processes"
        case .backups: "Backups"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .servers: "server.rack"
        case .discover: "sparkle.magnifyingglass"
        case .inspector: "wrench.and.screwdriver"
        case .profiles: "square.stack.3d.up"
        case .secrets: "key.fill"
        case .traffic: "waveform.path.ecg"
        case .processes: "cpu"
        case .backups: "clock.arrow.circlepath"
        }
    }

    public var searchPrompt: String {
        switch self {
        case .overview: "Filter servers, profiles, or traffic…"
        case .servers: "Filter servers, tools, env keys, or commands…"
        case .discover: "Search curated servers & official MCP Registry…"
        case .inspector: "Filter tools, resources, prompts, or console logs…"
        case .profiles: "Filter profiles or included servers…"
        case .secrets: "Filter secret keys, servers, or clients…"
        case .traffic: "Filter methods, servers, or payloads…"
        case .processes: "Filter running MCP processes by PID, name, or command…"
        case .backups: "Filter backups by client, reason, or path…"
        }
    }
}

public enum WorkspaceMode: String, CaseIterable, Identifiable {
    case demo
    case liveMac

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .demo: "Demo Workspace"
        case .liveMac: "Live Mac"
        }
    }

    public var toolbarLabel: String {
        switch self {
        case .demo: "Demo"
        case .liveMac: "Live Mac"
        }
    }

    public var subtitle: String {
        switch self {
        case .demo: "Isolated sample configs — zero changes to your real Mac"
        case .liveMac: "Scanning real MCP client configs & macOS Keychain"
        }
    }
}
