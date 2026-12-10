import Foundation
import SwitchboardCore

@main
struct SwitchboardProxyCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let first = args.first else {
            printUsage()
            Foundation.exit(64)
        }

        switch first {
        case "--help", "-h":
            printUsage()
            Foundation.exit(0)
        case "audit":
            await runAudit(args: Array(args.dropFirst()))
        case "probe":
            await runProbe(args: Array(args.dropFirst()))
        case "doctor":
            await runDoctor(args: Array(args.dropFirst()))
        case "mcp":
            await runBuiltInMCP(args: Array(args.dropFirst()))
        default:
            await runProxyOffCooperativePool(args: args)
        }
    }

    /// Runs the blocking stdio proxy loop on a dedicated OS thread (not Swift's cooperative pool).
    private static func runProxyOffCooperativePool(args: [String]) async {
        let code: Int32 = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let exitStatus = runProxyBlocking(args: args)
                continuation.resume(returning: exitStatus)
            }
        }
        Foundation.exit(code)
    }

    private static func runProxyBlocking(args: [String]) -> Int32 {
        var serverName = "unknown"
        var traceLogPath: String?
        var testSecretsPath: String?
        var targetCommand: String?
        var targetArgs: [String] = []

        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            if arg == "--" {
                if idx + 1 < args.count {
                    targetCommand = args[idx + 1]
                    targetArgs = Array(args[(idx + 2)...])
                }
                break
            } else if arg == "--server", idx + 1 < args.count {
                serverName = args[idx + 1]
                idx += 2
            } else if arg == "--trace-log", idx + 1 < args.count {
                traceLogPath = args[idx + 1]
                idx += 2
            } else if arg == "--test-secrets-json", idx + 1 < args.count {
                testSecretsPath = args[idx + 1]
                idx += 2
            } else {
                idx += 1
            }
        }

        guard let command = targetCommand else {
            fputs("switchboard-proxy error: missing `-- <command> [args...]`\n", stderr)
            return 64
        }

        let trafficStore: TrafficStore
        do {
            trafficStore = try resolveTrafficStore(traceLogPath: traceLogPath)
        } catch {
            fputs("switchboard-proxy error: \(error.localizedDescription)\n", stderr)
            return 64
        }

        let proxy = MCPStdioProxy(
            serverName: serverName,
            command: command,
            arguments: targetArgs,
            secretStore: makeSecretStore(testSecretsPath: testSecretsPath),
            trafficStore: trafficStore
        )

        do {
            return try proxy.run(installSignalHandlers: true)
        } catch {
            fputs("switchboard-proxy error: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func resolveTrafficStore(traceLogPath: String?) throws -> TrafficStore {
        let defaultRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".switchboard", isDirectory: true)
        guard let traceLogPath else {
            return TrafficStore(storageRoot: defaultRoot)
        }
        let candidate = URL(fileURLWithPath: traceLogPath).standardizedFileURL.resolvingSymlinksInPath()
        #if !DEBUG
        let allowedRoot = defaultRoot.standardizedFileURL.resolvingSymlinksInPath().path
        guard candidate.path.hasPrefix(allowedRoot + "/") else {
            throw MCPProxyError.unsafeTraceLogPath(candidate.path)
        }
        #endif
        return TrafficStore(logURL: candidate)
    }

    private static func runAudit(args: [String]) async {
        var homeURL = FileManager.default.homeDirectoryForCurrentUser
        var idx = 0
        while idx < args.count {
            if args[idx] == "--home", idx + 1 < args.count {
                homeURL = URL(fileURLWithPath: args[idx + 1])
                idx += 2
            } else {
                idx += 1
            }
        }

        let registry = ClientConfigRegistry(homeDirectory: homeURL)
        let backups = BackupManager(storageRoot: homeURL.appendingPathComponent(".switchboard", isDirectory: true))
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)
        let snapshots = await store.discoverAll()
        let findings = SecretDetector.scan(snapshots: snapshots)

        let existing = snapshots.filter(\.exists)
        let allServers = existing.flatMap(\.servers)
        let plaintextFindings = findings.filter { !$0.isKeychainReference }
        let securedFindings = findings.filter(\.isKeychainReference)

        let report: [String: Any] = [
            "clientsDiscovered": existing.count,
            "totalServers": allServers.count,
            "activeServers": allServers.filter(\.enabled).count,
            "plaintextSecretsCount": plaintextFindings.count,
            "keychainSecuredCount": securedFindings.count,
            "estimatedContextTokens": existing.reduce(0) { $0 + $1.totalEstimatedTokens },
            "clients": existing.map { snap -> [String: Any] in
                [
                    "client": snap.client.rawValue,
                    "servers": snap.servers.count,
                    "activeServers": snap.activeServerCount,
                    "parseError": snap.parseError as Any,
                ]
            },
        ]

        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            print(json)
            Foundation.exit(0)
        }
        Foundation.exit(1)
    }

    private static func runProbe(args: [String]) async {
        var serverName = "probed-server"
        var testSecretsPath: String?
        var command: String?
        var targetArgs: [String] = []

        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            if arg == "--" {
                if idx + 1 < args.count {
                    command = args[idx + 1]
                    targetArgs = Array(args[(idx + 2)...])
                }
                break
            } else if arg == "--server", idx + 1 < args.count {
                serverName = args[idx + 1]
                idx += 2
            } else if arg == "--test-secrets-json", idx + 1 < args.count {
                testSecretsPath = args[idx + 1]
                idx += 2
            } else {
                idx += 1
            }
        }

        guard let command else {
            fputs("switchboard-proxy probe error: missing `-- <command> [args...]`\n", stderr)
            Foundation.exit(64)
        }

        let safeProbeEnv = ProcessInfo.processInfo.environment.filter { _, val in
            KeychainReference.isReference(val)
        }
        let server = MCPServerConfig(
            name: serverName,
            client: .claudeCode,
            transport: .stdio(command: command, args: targetArgs),
            env: safeProbeEnv
        )
        let prober = MCPServerProber(timeoutSeconds: 8.0)
        let result = await prober.probe(
            server: server,
            secretStore: makeSecretStore(testSecretsPath: testSecretsPath)
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(result), let json = String(data: data, encoding: .utf8) {
            print(json)
            Foundation.exit(result.succeeded ? 0 : 1)
        }
        Foundation.exit(1)
    }

    private static func makeSecretStore(testSecretsPath: String?) -> any SecretStore {
        #if DEBUG
        if let testSecretsPath {
            let url = URL(fileURLWithPath: testSecretsPath)
            if let data = try? Data(contentsOf: url),
               let dict = try? JSONDecoder().decode([String: String].self, from: data) {
                return InMemorySecretStore(initial: dict)
            }
            return InMemorySecretStore()
        }
        #else
        _ = testSecretsPath
        #endif
        return KeychainSecretStore()
    }

    private static func runDoctor(args: [String]) async {
        var homeURL = FileManager.default.homeDirectoryForCurrentUser
        var budget = 200_000
        var idx = 0
        while idx < args.count {
            if args[idx] == "--home", idx + 1 < args.count {
                homeURL = URL(fileURLWithPath: args[idx + 1])
                idx += 2
            } else if args[idx] == "--budget", idx + 1 < args.count, let parsed = Int(args[idx + 1]) {
                budget = parsed
                idx += 2
            } else {
                idx += 1
            }
        }

        let registry = ClientConfigRegistry(homeDirectory: homeURL)
        let backups = BackupManager(storageRoot: homeURL.appendingPathComponent(".switchboard", isDirectory: true))
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)
        let snapshots = await store.discoverAll()
        let doctor = MCPDoctorService()
        let report = doctor.diagnose(
            snapshots: snapshots,
            secretStore: InMemorySecretStore(),
            proxyBinaryPath: CommandLine.arguments.first ?? "/usr/local/bin/switchboard-proxy",
            contextBudget: budget,
            skipExecutableChecks: false,
            skipKeychainVerification: true
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report), let json = String(data: data, encoding: .utf8) {
            print(json)
            Foundation.exit(0)
        }
        Foundation.exit(1)
    }

    private static func runBuiltInMCP(args: [String]) async {
        var homeURL = FileManager.default.homeDirectoryForCurrentUser
        var idx = 0
        while idx < args.count {
            if args[idx] == "--home", idx + 1 < args.count {
                homeURL = URL(fileURLWithPath: args[idx + 1])
                idx += 2
            } else {
                idx += 1
            }
        }
        let server = SwitchboardMCPServer(homeDirectory: homeURL)
        await server.runStdio()
        Foundation.exit(0)
    }

    private static func printUsage() {
        let usage = """
        switchboard-proxy — Switchboard MCP stdio interceptor, diagnostics CLI & built-in MCP server

        Usage:
          switchboard-proxy --server <name> [--trace-log <path>] -- <command> [args...]
          switchboard-proxy audit --home <directory>
          switchboard-proxy doctor --home <directory> [--budget <tokens>]
          switchboard-proxy probe --server <name> -- <command> [args...]
          switchboard-proxy mcp [--home <directory>]
        """
        print(usage)
    }
}
