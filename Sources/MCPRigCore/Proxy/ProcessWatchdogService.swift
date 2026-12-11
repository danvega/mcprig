import Darwin
import Foundation

/// Snapshot of a currently running local MCP server process detected on macOS.
public struct RunningMCPProcess: Identifiable, Equatable, Sendable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let ppid: Int32
    public let cpuPercent: Double
    public let memoryMB: Double
    public let elapsedTime: String
    public let commandName: String
    public let matchedServerName: String?
    public let redactedCommandLine: String
    public let isOrphaned: Bool

    public init(
        pid: Int32,
        ppid: Int32,
        cpuPercent: Double,
        memoryMB: Double,
        elapsedTime: String,
        commandName: String,
        matchedServerName: String?,
        redactedCommandLine: String,
        isOrphaned: Bool
    ) {
        self.pid = pid
        self.ppid = ppid
        self.cpuPercent = cpuPercent
        self.memoryMB = memoryMB
        self.elapsedTime = elapsedTime
        self.commandName = commandName
        self.matchedServerName = matchedServerName
        self.redactedCommandLine = redactedCommandLine
        self.isOrphaned = isOrphaned
    }
}

/// Scans running local macOS processes to surface active & orphaned/zombie stdio MCP servers,
/// calculate live CPU/RAM usage, and cleanly terminate or reap orphaned child processes.
public struct ProcessWatchdogService: Sendable {
    public init() {}

    public func listRunningMCPProcesses(
        configuredServers: [MCPServerConfig],
        redactor: SecretRedactor = SecretRedactor()
    ) async -> [RunningMCPProcess] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let output = Self.runPS()
                let parsed = Self.parsePSOutput(
                    output,
                    configuredServers: configuredServers,
                    redactor: redactor,
                    currentPID: ProcessInfo.processInfo.processIdentifier
                )
                continuation.resume(returning: parsed)
            }
        }
    }

    @discardableResult
    public func terminate(pid: Int32, force: Bool = false) -> Bool {
        guard pid > 1, pid != ProcessInfo.processInfo.processIdentifier else { return false }
        let sig = force ? SIGKILL : SIGTERM
        return Darwin.kill(pid, sig) == 0
    }

    private static func buildServerNeedles(
        from configuredServers: [MCPServerConfig]
    ) -> [(name: String, needle: String)] {
        let ignoredTokens: Set<String> = ["npx", "node", "python3", "java", "-y"]
        var needles: [(name: String, needle: String)] = []
        for server in configuredServers {
            guard case .stdio = server.transport else { continue }
            var rawTokens: [String] = []
            if let cmd = server.effectiveCommand {
                rawTokens.append(cmd)
            }
            rawTokens.append(contentsOf: server.effectiveArgs)
            let candidates = rawTokens
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 4 && !ignoredTokens.contains($0) }
            if let distinctive = candidates.max(by: { $0.count < $1.count }) {
                needles.append((name: server.name, needle: distinctive.lowercased()))
            }
        }
        return needles
    }

    public static func parsePSOutput(
        _ output: String,
        configuredServers: [MCPServerConfig],
        redactor: SecretRedactor = SecretRedactor(),
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier
    ) -> [RunningMCPProcess] {
        let serverNeedles = buildServerNeedles(from: configuredServers)

        var results: [RunningMCPProcess] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let fields = line.split(maxSplits: 6, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard fields.count >= 7,
                  let pid = Int32(fields[0]),
                  let ppid = Int32(fields[1]),
                  pid != currentPID else { continue }

            let cpu = Double(fields[2]) ?? 0
            let rssKB = Double(fields[3]) ?? 0
            let elapsed = String(fields[4])
            let comm = URL(fileURLWithPath: String(fields[5])).lastPathComponent
            let fullArgs = String(fields[6])
            let lowered = fullArgs.lowercased()

            // Skip MCP Rig GUI, grep/ps probes, and Electron/Chromium renderer/GPU/utility helpers.
            let isBrowserHelper = lowered.contains("--type=renderer")
                || lowered.contains("--type=gpu-process")
                || lowered.contains("--type=utility")
                || lowered.contains("--type=crashpad")
                || lowered.contains("helper.app/")
                || lowered.contains("helper (")
            if comm == "MCP Rig" || comm == "ps" || lowered.contains("grep ") || isBrowserHelper { continue }

            let matchedServer = serverNeedles.first { lowered.contains($0.needle) }?.name
            let looksLikeMCP = matchedServer != nil
                || lowered.contains("mcprig-proxy")
                || lowered.contains("modelcontextprotocol")
                || lowered.contains("-mcp")
                || lowered.contains("mcp-server")
                || lowered.contains("mcp_server")
                || lowered.contains("/mcp")
                || lowered.contains("fastmcp")
                || lowered.hasSuffix(" mcp")
                || lowered.contains(" mcp ")

            guard looksLikeMCP else { continue }

            // `ppid == 1` (launchd) on a stdio MCP child indicates its parent IDE/agent exited without reaping it.
            let isOrphan = ppid == 1
            results.append(RunningMCPProcess(
                pid: pid,
                ppid: ppid,
                cpuPercent: cpu,
                memoryMB: (rssKB / 1024.0 * 10).rounded() / 10,
                elapsedTime: elapsed,
                commandName: comm,
                matchedServerName: matchedServer,
                redactedCommandLine: redactor.redact(fullArgs),
                isOrphaned: isOrphan
            ))
        }
        return results.sorted { lhs, rhs in
            if lhs.isOrphaned != rhs.isOrphaned { return lhs.isOrphaned }
            return lhs.memoryMB > rhs.memoryMB
        }
    }

    private static func runPS() -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid=,ppid=,pcpu=,rss=,etime=,comm=,args="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            // swiftlint:disable:next optional_data_string_conversion
            return String(decoding: data, as: UTF8.self)
        } catch {
            return ""
        }
    }
}
