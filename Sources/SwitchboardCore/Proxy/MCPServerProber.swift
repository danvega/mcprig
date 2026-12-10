import Foundation
import OSLog

/// Synchronized lifecycle controller for an external `Process` with deterministic
/// `SIGTERM` -> `SIGKILL` escalation and zero cross-thread data races.
final class ManagedProcessHandle: Sendable {
    // SAFETY: All access to `process` is serialized through `lock`.
    private struct State: @unchecked Sendable {
        var process: Process?
        var terminated: Bool = false
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    init(_ process: Process) {
        lock.withLock { $0.process = process }
    }

    func beginRun() -> Bool {
        lock.withLock { state in
            !state.terminated && state.process != nil
        }
    }

    func terminateGracefully(killAfterSeconds: TimeInterval = 0.8) {
        let pidToKill: Int32? = lock.withLock { state in
            guard !state.terminated, let proc = state.process else { return nil }
            state.terminated = true
            guard proc.isRunning else { return nil }
            let pid = proc.processIdentifier
            proc.terminate()
            return pid
        }

        guard let pid = pidToKill, pid > 0 else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + killAfterSeconds) { [weak self] in
            guard let self else { return }
            let stillRunning = self.lock.withLock { $0.process?.isRunning == true }
            if stillRunning && kill(pid, 0) == 0 {
                _ = kill(pid, SIGKILL)
            }
        }
    }

    func finishAndClear() {
        let proc: Process? = lock.withLock { state in
            let current = state.process
            state.process = nil
            state.terminated = true
            return current
        }
        if let proc, proc.isRunning {
            let pid = proc.processIdentifier
            proc.terminate()
            let deadline = Date().addingTimeInterval(0.6)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if proc.isRunning && pid > 0 {
                _ = kill(pid, SIGKILL)
            }
            proc.waitUntilExit()
        }
    }
}

/// Directly probes a stdio MCP server via JSON-RPC `initialize` -> `tools/list` to measure
/// exact tool count, tool schema token footprint, and startup latency.
/// Drains stdout & stderr concurrently (preventing 64 KB pipe deadlocks), supports Task cancellation,
/// redacts stderr output, and surfaces JSON-RPC errors as failures.
public struct MCPServerProber: Sendable {
    private static let logger = Logger(subsystem: "dev.danvega.switchboard", category: "MCPServerProber")
    public let timeoutSeconds: TimeInterval

    public init(timeoutSeconds: TimeInterval = 8.0) {
        self.timeoutSeconds = timeoutSeconds
    }

    public func probe(
        server: MCPServerConfig,
        secretStore: any SecretStore
    ) async -> ServerProbeResult {
        guard let command = server.effectiveCommand else {
            return ServerProbeResult(
                serverName: server.name,
                succeeded: false,
                errorMessage: "Live stdio probing is only available for stdio servers."
            )
        }

        let startTime = Date()
        let trustedBaseEnv = ExecutableResolver.sanitizedBaseEnvironment()
        guard let executableURL = ExecutableResolver.resolve(command, environment: trustedBaseEnv) else {
            return ServerProbeResult(
                serverName: server.name,
                succeeded: false,
                errorMessage: "Executable '\(command)' was not found in trusted PATH."
            )
        }

        let resolvedEnv: [String: String]
        let knownSecrets: [String]
        do {
            let pair = try SecretMigrationService.resolveEnvironment(server.env, using: secretStore)
            let filteredServerEnv = pair.resolved.filter { !$0.key.hasPrefix("DYLD_") }
            resolvedEnv = trustedBaseEnv.merging(filteredServerEnv) { _, new in new }
            knownSecrets = pair.injectedSecrets
        } catch {
            return ServerProbeResult(
                serverName: server.name,
                succeeded: false,
                errorMessage: "Failed to resolve Keychain secrets: \(error.localizedDescription)"
            )
        }

        let redactor = SecretRedactor(knownSecrets: knownSecrets)
        let process = Process()
        process.executableURL = executableURL
        process.arguments = server.effectiveArgs
        process.environment = resolvedEnv
        let handle = ManagedProcessHandle(process)

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = self.runSynchronousProbe(
                        serverName: server.name,
                        process: process,
                        handle: handle,
                        redactor: redactor,
                        startTime: startTime
                    )
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            handle.terminateGracefully(killAfterSeconds: 0.3)
        }
    }

    private func runSynchronousProbe(
        serverName: String,
        process: Process,
        handle: ManagedProcessHandle,
        redactor: SecretRedactor,
        startTime: Date
    ) -> ServerProbeResult {
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let timeoutWork = DispatchWorkItem { [handle] in
            handle.terminateGracefully(killAfterSeconds: 0.5)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + timeoutSeconds,
            execute: timeoutWork
        )

        let stderrBuffer = OSAllocatedUnfairLock(initialState: Data())
        let stderrGroup = DispatchGroup()

        defer {
            timeoutWork.cancel()
            try? stdinPipe.fileHandleForWriting.close()
            handle.finishAndClear()
            _ = stderrGroup.wait(timeout: .now() + 0.5)
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
        }

        guard handle.beginRun() else {
            return ServerProbeResult(
                serverName: serverName,
                succeeded: false,
                errorMessage: "Probe cancelled before launch."
            )
        }

        do {
            try process.run()
        } catch {
            return ServerProbeResult(
                serverName: serverName,
                succeeded: false,
                errorMessage: "Failed to launch server: \(redactor.redact(error.localizedDescription))"
            )
        }

        startStderrDrain(from: stderrPipe.fileHandleForReading, into: stderrBuffer, group: stderrGroup)
        writeHandshakeFrames(to: stdinPipe.fileHandleForWriting)
        let (initResponse, toolsResponse) = readProbeResponses(
            from: stdoutPipe.fileHandleForReading,
            startTime: startTime
        )
        let latencyMs = Date().timeIntervalSince(startTime) * 1_000.0

        timeoutWork.cancel()
        try? stdinPipe.fileHandleForWriting.close()
        handle.finishAndClear()
        _ = stderrGroup.wait(timeout: .now() + 0.5)

        guard let toolsResponse else {
            return makeTimeoutResult(
                serverName: serverName,
                capturedStderr: stderrBuffer.withLock { $0 },
                redactor: redactor,
                latencyMs: latencyMs
            )
        }

        return parseProbeResult(
            serverName: serverName,
            initResponse: initResponse,
            toolsResponse: toolsResponse,
            redactor: redactor,
            latencyMs: latencyMs
        )
    }

    private func startStderrDrain(
        from stderrReader: FileHandle,
        into stderrBuffer: OSAllocatedUnfairLock<Data>,
        group: DispatchGroup
    ) {
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { group.leave() }
            while true {
                let chunk = stderrReader.availableData
                if chunk.isEmpty { break }
                stderrBuffer.withLock { buf in
                    if buf.count < 32_768 {
                        buf.append(chunk.prefix(32_768 - buf.count))
                    }
                }
            }
        }
    }

    private func makeTimeoutResult(
        serverName: String,
        capturedStderr: Data,
        redactor: SecretRedactor,
        latencyMs: Double
    ) -> ServerProbeResult {
        // swiftlint:disable:next optional_data_string_conversion
        let rawText = String(decoding: capturedStderr, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeText = redactor.redact(rawText)
        let msg = safeText.isEmpty
            ? "Timed out waiting for MCP tools/list response after \(Int(timeoutSeconds))s."
            : "Server exited before tools/list: \(safeText.prefix(240))"
        return ServerProbeResult(
            serverName: serverName,
            succeeded: false,
            latencyMs: latencyMs,
            errorMessage: msg
        )
    }

    private func writeHandshakeFrames(to handle: FileHandle) {
        let initMsg = #"{"jsonrpc":"2.0","id":1,"method":"initialize","# +
            #""params":{"protocolVersion":"2024-11-05","capabilities":{},"# +
            #""clientInfo":{"name":"Switchboard","version":"1.0.0"}}}"#
        let requests = [
            initMsg,
            #"{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#,
        ]
        for line in requests {
            if let payload = (line + "\n").data(using: .utf8) {
                try? handle.write(contentsOf: payload)
            }
        }
    }

    private func readProbeResponses(
        from stdoutHandle: FileHandle,
        startTime: Date
    ) -> (initResponse: [String: Any]?, toolsResponse: [String: Any]?) {
        var buffer = Data()
        var initResponse: [String: Any]?
        var toolsResponse: [String: Any]?

        while Date().timeIntervalSince(startTime) < timeoutSeconds {
            let chunk = stdoutHandle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)

            while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: 0..<newlineIndex)
                buffer.removeSubrange(0...newlineIndex)
                guard !lineData.isEmpty,
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    continue
                }
                switch JSONRPCHelper.extractID(obj["id"]) {
                case "1": initResponse = obj
                case "2": toolsResponse = obj
                default: break
                }
            }
            if initResponse != nil && toolsResponse != nil { break }
        }
        return (initResponse, toolsResponse)
    }

    private func parseProbeResult(
        serverName: String,
        initResponse: [String: Any]?,
        toolsResponse: [String: Any],
        redactor: SecretRedactor,
        latencyMs: Double
    ) -> ServerProbeResult {
        // Explicitly surface JSON-RPC error responses as probe failures!
        if let errObj = (toolsResponse["error"] as? [String: Any]) ?? (initResponse?["error"] as? [String: Any]) {
            let errMsg = (errObj["message"] as? String) ?? "JSON-RPC error returned by server."
            return ServerProbeResult(
                serverName: serverName,
                succeeded: false,
                latencyMs: latencyMs,
                errorMessage: redactor.redact(errMsg)
            )
        }

        let initResult = initResponse?["result"] as? [String: Any]
        let serverInfo = initResult?["serverInfo"] as? [String: Any]
        let title = (serverInfo?["name"] as? String).map { redactor.redact($0) }
        let version = serverInfo?["version"] as? String
        let protocolVersion = initResult?["protocolVersion"] as? String

        let toolsResult = toolsResponse["result"] as? [String: Any]
        let rawTools = (toolsResult?["tools"] as? [[String: Any]]) ?? []
        let summaries = rawTools.compactMap { toolDict -> MCPToolSummary? in
            guard let name = toolDict["name"] as? String else { return nil }
            let desc = redactor.redact((toolDict["description"] as? String) ?? "")
            let tokens = TokenEstimator.estimateTokens(forJSONObject: toolDict)
            return MCPToolSummary(name: name, description: desc, estimatedTokens: tokens)
        }

        let totalTokens = summaries.reduce(0) { $0 + $1.estimatedTokens }
        Self.logger.info("Probed \(serverName, privacy: .public): \(summaries.count) tools, \(totalTokens) tokens")
        return ServerProbeResult(
            serverName: serverName,
            succeeded: true,
            serverTitle: title,
            serverVersion: version,
            protocolVersion: protocolVersion,
            tools: summaries,
            totalSchemaTokens: totalTokens,
            latencyMs: latencyMs
        )
    }
}
