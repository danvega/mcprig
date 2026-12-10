import Darwin
import Foundation
import OSLog

/// Tracks JSON-RPC request start times and methods for latency + method correlation.
/// Caps retained entries to prevent unbounded memory growth if a server drops responses.
public final class RequestTracker: Sendable {
    private struct InFlight: Sendable {
        let method: String
        let startedAt: Date
    }

    private struct Storage: Sendable {
        var entries: [String: InFlight] = [:]
        var order: [String] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: Storage())
    private let maxEntries: Int

    public init(maxEntries: Int = 1_000) {
        self.maxEntries = maxEntries
    }

    public func recordRequest(id: String, method: String, at date: Date = Date()) {
        state.withLock { storage in
            storage.entries[id] = InFlight(method: method, startedAt: date)
            storage.order.append(id)
            while storage.entries.count > maxEntries, !storage.order.isEmpty {
                let oldest = storage.order.removeFirst()
                storage.entries.removeValue(forKey: oldest)
            }
        }
    }

    public func completeRequest(id: String, at date: Date = Date()) -> (method: String, latencyMs: Double)? {
        state.withLock { storage in
            guard let entry = storage.entries.removeValue(forKey: id) else { return nil }
            if storage.order.count > maxEntries * 2 {
                storage.order.removeAll { storage.entries[$0] == nil }
            }
            return (entry.method, date.timeIntervalSince(entry.startedAt) * 1_000.0)
        }
    }
}

/// Parses individual JSON-RPC 2.0 lines into redacted `TrafficEvent` records.
public struct JSONRPCFrameInspector: Sendable {
    public let serverName: String
    public let redactor: SecretRedactor
    public let tracker: RequestTracker

    public init(serverName: String, redactor: SecretRedactor, tracker: RequestTracker = RequestTracker()) {
        self.serverName = serverName
        self.redactor = redactor
        self.tracker = tracker
    }

    public func inspectClientToServer(line: String, at timestamp: Date = Date()) -> TrafficEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let method = (json["method"] as? String) ?? "unknown"
        let rpcID = JSONRPCHelper.extractID(json["id"])
        if let rpcID {
            tracker.recordRequest(id: rpcID, method: method, at: timestamp)
        }
        let redacted = redactor.redact(trimmed)
        return TrafficEvent(
            timestamp: timestamp,
            serverName: serverName,
            direction: rpcID == nil ? .notification : .request,
            method: method,
            jsonRPCID: rpcID,
            latencyMs: nil,
            estimatedTokens: TokenEstimator.estimateTokens(for: redacted),
            isError: false,
            redactedPayload: redacted
        )
    }

    public func inspectServerToClient(line: String, at timestamp: Date = Date()) -> TrafficEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let rpcID = JSONRPCHelper.extractID(json["id"])
        let hasError = json["error"] != nil
        var method = (json["method"] as? String) ?? "response"
        var latencyMs: Double?

        if let rpcID, let matched = tracker.completeRequest(id: rpcID, at: timestamp) {
            method = matched.method
            latencyMs = matched.latencyMs
        }

        let redacted = redactor.redact(trimmed)
        let direction: TrafficDirection = hasError
            ? .error
            : (rpcID == nil ? .notification : .response)

        return TrafficEvent(
            timestamp: timestamp,
            serverName: serverName,
            direction: direction,
            method: method,
            jsonRPCID: rpcID,
            latencyMs: latencyMs,
            estimatedTokens: TokenEstimator.estimateTokens(for: redacted),
            isError: hasError,
            redactedPayload: redacted
        )
    }
}

/// Bidirectional stdio JSON-RPC 2.0 proxy:
/// 1. Resolves `keychain://switchboard/...` secrets in memory (fails closed if missing).
/// 2. Ignores `SIGPIPE` and handles `SIGTERM`/`SIGINT` so child processes are never orphaned.
/// 3. Never deadlocks when the child exits before client stdin closes.
/// 4. Line-buffers stderr with lossy UTF-8 decoding so split secrets never escape redaction.
/// 5. Persists redacted traffic events in deterministic order via a single serial queue.
public struct MCPStdioProxy: Sendable {
    private static let logger = Logger(subsystem: "dev.danvega.switchboard", category: "MCPStdioProxy")

    public let serverName: String
    public let command: String
    public let arguments: [String]
    public let secretStore: any SecretStore
    public let trafficStore: TrafficStore
    public let shutdownGraceSeconds: TimeInterval

    public init(
        serverName: String,
        command: String,
        arguments: [String],
        secretStore: any SecretStore,
        trafficStore: TrafficStore,
        shutdownGraceSeconds: TimeInterval = 2.0
    ) {
        self.serverName = serverName
        self.command = command
        self.arguments = arguments
        self.secretStore = secretStore
        self.trafficStore = trafficStore
        self.shutdownGraceSeconds = shutdownGraceSeconds
    }

    // SAFETY: Each Pipe end is owned exclusively by one pump thread.
    private struct ChildPipes: @unchecked Sendable {
        let stdin: Pipe
        let stdout: Pipe
        let stderr: Pipe
    }

    /// Runs the stdio proxy loop synchronously on a dedicated OS thread until child exit.
    public func run(
        inputHandle: FileHandle = .standardInput,
        outputHandle: FileHandle = .standardOutput,
        errorHandle: FileHandle = .standardError,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        installSignalHandlers: Bool = false
    ) throws -> Int32 {
        // Prevent SIGPIPE from killing the proxy before cleanup/log flushing.
        signal(SIGPIPE, SIG_IGN)

        let (resolvedEnv, knownSecrets) = try SecretMigrationService.resolveEnvironment(
            environment,
            using: secretStore
        )

        guard let executableURL = ExecutableResolver.resolve(command, environment: resolvedEnv) else {
            throw MCPProxyError.executableNotFound(command)
        }

        let redactor = SecretRedactor(knownSecrets: knownSecrets)
        let inspector = JSONRPCFrameInspector(serverName: serverName, redactor: redactor)

        let child = Process()
        child.executableURL = executableURL
        child.arguments = arguments
        child.environment = resolvedEnv

        let pipes = ChildPipes(stdin: Pipe(), stdout: Pipe(), stderr: Pipe())
        child.standardInput = pipes.stdin
        child.standardOutput = pipes.stdout
        child.standardError = pipes.stderr

        let handle = ManagedProcessHandle(child)
        var signalSources: [any DispatchSourceSignal] = []
        if installSignalHandlers {
            signalSources = Self.installTerminationSignals(handle: handle)
        }

        defer {
            signalSources.forEach { $0.cancel() }
            try? pipes.stdin.fileHandleForWriting.close()
            handle.finishAndClear()
        }

        try child.run()

        // Single serial writer preserves strict frame ordering and avoids spawning unbounded Tasks.
        let logQueue = DispatchQueue(label: "dev.danvega.switchboard.proxy.log")
        let logURL = trafficStore.logURL
        let recordEvent: @Sendable (TrafficEvent) -> Void = { event in
            logQueue.async {
                try? TrafficStore.appendSynchronously(event, to: logURL)
            }
        }

        let childOutputGroup = startPumps(
            input: inputHandle,
            output: outputHandle,
            errorOut: errorHandle,
            pipes: pipes,
            handle: handle,
            inspector: inspector,
            redactor: redactor,
            recordEvent: recordEvent
        )

        // Wait for child exit and child stdout/stderr EOF ONLY — never block on client stdin EOF!
        child.waitUntilExit()
        childOutputGroup.wait()
        logQueue.sync {}

        Self.logger.info("Proxy for \(serverName, privacy: .public) exited with status \(child.terminationStatus)")
        return child.terminationStatus
    }

    // swiftlint:disable:next function_parameter_count
    private func startPumps(
        input: FileHandle,
        output: FileHandle,
        errorOut: FileHandle,
        pipes: ChildPipes,
        handle: ManagedProcessHandle,
        inspector: JSONRPCFrameInspector,
        redactor: SecretRedactor,
        recordEvent: @escaping @Sendable (TrafficEvent) -> Void
    ) -> DispatchGroup {
        let grace = shutdownGraceSeconds
        let storageRoot = trafficStore.logURL.deletingLastPathComponent()
        let name = serverName
        let outputLock = OSAllocatedUnfairLock()
        let writeToClient: @Sendable (String) -> Bool = { line in
            outputLock.withLock { (try? output.write(contentsOf: Data((line + "\n").utf8))) != nil }
        }

        // Pump 1: Client stdin -> Child stdin (Toolsets, Rug-Pull blocks, Map-Local mocks)
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                try? pipes.stdin.fileHandleForWriting.close()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + grace) {
                    handle.terminateGracefully(killAfterSeconds: 0.5)
                }
            }
            Self.readLines(from: input) { line in
                Self.processClientLine(
                    line,
                    serverName: name,
                    storageRoot: storageRoot,
                    childStdin: pipes.stdin.fileHandleForWriting,
                    inspector: inspector,
                    writeToClient: writeToClient,
                    recordEvent: recordEvent
                )
            }
        }

        let childOutputGroup = DispatchGroup()

        // Pump 2: Child stdout -> Client stdout (Toolsets filtering, Rug-Pull Shield, response redaction)
        childOutputGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { childOutputGroup.leave() }
            Self.readLines(from: pipes.stdout.fileHandleForReading) { line in
                Self.processServerLine(
                    line,
                    serverName: name,
                    storageRoot: storageRoot,
                    inspector: inspector,
                    redactor: redactor,
                    writeToClient: writeToClient,
                    recordEvent: recordEvent
                )
            }
        }

        // Pump 3: Child stderr -> Client stderr
        childOutputGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { childOutputGroup.leave() }
            Self.pumpRedactedStderr(from: pipes.stderr.fileHandleForReading, to: errorOut, redactor: redactor)
        }
        return childOutputGroup
    }

    // swiftlint:disable:next function_parameter_count
    private static func processClientLine(
        _ line: String,
        serverName: String,
        storageRoot: URL,
        childStdin: FileHandle,
        inspector: JSONRPCFrameInspector,
        writeToClient: @Sendable (String) -> Bool,
        recordEvent: @Sendable (TrafficEvent) -> Void
    ) -> Bool {
        if let event = inspector.inspectClientToServer(line: line) {
            recordEvent(event)
        }
        let (policy, quarantined) = ProxyPolicyEnforcer.loadSynchronously(serverName: serverName, storageRoot: storageRoot)
        switch ProxyPolicyEnforcer.evaluateClientRequest(line: line, policy: policy, quarantinedTools: quarantined) {
        case .forward:
            return (try? childStdin.write(contentsOf: Data((line + "\n").utf8))) != nil
        case .syntheticResponse(let synthLine, _):
            if let event = inspector.inspectServerToClient(line: synthLine) {
                recordEvent(event)
            }
            return writeToClient(synthLine)
        }
    }

    // swiftlint:disable:next function_parameter_count
    private static func processServerLine(
        _ line: String,
        serverName: String,
        storageRoot: URL,
        inspector: JSONRPCFrameInspector,
        redactor: SecretRedactor,
        writeToClient: @Sendable (String) -> Bool,
        recordEvent: @Sendable (TrafficEvent) -> Void
    ) -> Bool {
        let (policy, _) = ProxyPolicyEnforcer.loadSynchronously(serverName: serverName, storageRoot: storageRoot)
        let outcome = ProxyPolicyEnforcer.filterServerResponse(
            line: line,
            serverName: serverName,
            policy: policy,
            redactor: redactor
        )
        if !outcome.newQuarantineAlerts.isEmpty {
            ProxyPolicyEnforcer.persistAlertsSynchronously(outcome.newQuarantineAlerts, storageRoot: storageRoot)
        }
        if let event = inspector.inspectServerToClient(line: outcome.line) {
            recordEvent(event)
        }
        return writeToClient(outcome.line)
    }

    private static func installTerminationSignals(handle: ManagedProcessHandle) -> [any DispatchSourceSignal] {
        var sources: [any DispatchSourceSignal] = []
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .global(qos: .userInitiated))
            src.setEventHandler {
                handle.terminateGracefully(killAfterSeconds: 0.5)
            }
            src.resume()
            sources.append(src)
        }
        return sources
    }

    private static func readLines(from source: FileHandle, handleLine: (String) -> Bool) {
        var buffer = Data()
        while true {
            let chunk = source.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: 0..<newlineIndex)
                buffer.removeSubrange(0...newlineIndex)
                // swiftlint:disable:next optional_data_string_conversion
                let line = String(decoding: lineData, as: UTF8.self)
                if !handleLine(line) { return }
            }
        }
        if !buffer.isEmpty {
            // swiftlint:disable:next optional_data_string_conversion
            _ = handleLine(String(decoding: buffer, as: UTF8.self))
        }
    }

    /// Line-buffers stderr (up to 64 KB cap per line) and decodes lossily as UTF-8
    /// so neither chunk boundaries nor split multi-byte characters can bypass redaction.
    private static func pumpRedactedStderr(
        from source: FileHandle,
        to destination: FileHandle,
        redactor: SecretRedactor
    ) {
        let maxLineBytes = 65_536
        var buffer = Data()

        func flushLine(_ data: Data, appendNewline: Bool) {
            // swiftlint:disable:next optional_data_string_conversion
            let decoded = String(decoding: data, as: UTF8.self)
            var safe = redactor.redact(decoded)
            if appendNewline { safe.append("\n") }
            if let safeData = safe.data(using: .utf8) {
                try? destination.write(contentsOf: safeData)
            }
        }

        while true {
            let chunk = source.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)

            while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: 0..<newlineIndex)
                buffer.removeSubrange(0...newlineIndex)
                flushLine(lineData, appendNewline: true)
            }

            if buffer.count >= maxLineBytes {
                flushLine(buffer, appendNewline: false)
                buffer.removeAll(keepingCapacity: true)
            }
        }

        if !buffer.isEmpty {
            flushLine(buffer, appendNewline: false)
        }
    }
}
