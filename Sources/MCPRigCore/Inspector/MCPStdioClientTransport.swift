import Foundation
import OSLog

/// Persistent stdio JSON-RPC client transport for the interactive MCP Inspector.
/// Keeps a local MCP server process alive across multiple requests, drains stdout/stderr
/// concurrently without deadlocking, and guarantees clean `SIGTERM` -> `SIGKILL` shutdown.
final class MCPStdioClientTransport: Sendable {
    typealias LineCallback = @Sendable (String) -> Void

    // SAFETY: All mutable fields in State are exclusively accessed while holding `lock`.
    private struct State: @unchecked Sendable {
        var stdinWriter: FileHandle?
        var pending: [String: CheckedContinuation<Data, any Error>] = [:]
        var stdoutPollutants: [String] = []
        var isClosed: Bool = false
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let processHandle: ManagedProcessHandle
    private let stdoutReader: FileHandle
    private let stderrReader: FileHandle
    private let redactor: SecretRedactor
    private let onStderrLine: LineCallback
    private let onNotification: LineCallback

    init(
        executableURL: URL,
        arguments: [String],
        workingDirectory: URL?,
        environment: [String: String],
        redactor: SecretRedactor,
        onStderrLine: @escaping LineCallback,
        onNotification: @escaping LineCallback
    ) throws {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = environment
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        self.processHandle = ManagedProcessHandle(process)
        self.stdoutReader = stdoutPipe.fileHandleForReading
        self.stderrReader = stderrPipe.fileHandleForReading
        self.redactor = redactor
        self.onStderrLine = onStderrLine
        self.onNotification = onNotification

        lock.withLock { $0.stdinWriter = stdinPipe.fileHandleForWriting }

        do {
            try process.run()
        } catch {
            try? stdinPipe.fileHandleForWriting.close()
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
            throw MCPInspectorError.connectionClosed(redactor.redact(error.localizedDescription))
        }

        startStdoutLoop()
        startStderrLoop()
    }

    func sendNotification(line: String) throws {
        let writer: FileHandle? = lock.withLock { $0.isClosed ? nil : $0.stdinWriter }
        guard let writer else {
            throw MCPInspectorError.connectionClosed("stdio transport is closed.")
        }
        let payload = Data((line + "\n").utf8)
        do {
            try writer.write(contentsOf: payload)
        } catch {
            throw MCPInspectorError.connectionClosed(redactor.redact(error.localizedDescription))
        }
    }

    func sendRequest(id: String, method: String, line: String, timeoutSeconds: TimeInterval = 15.0) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let writer: FileHandle? = lock.withLock { state in
                guard !state.isClosed, let handle = state.stdinWriter else { return nil }
                state.pending[id] = continuation
                return handle
            }

            guard let writer else {
                continuation.resume(throwing: MCPInspectorError.connectionClosed("stdio transport is closed."))
                return
            }

            let payload = Data((line + "\n").utf8)
            do {
                try writer.write(contentsOf: payload)
            } catch {
                if let pendingCont = lock.withLock({ $0.pending.removeValue(forKey: id) }) {
                    pendingCont.resume(throwing: MCPInspectorError.connectionClosed(redactor.redact(error.localizedDescription)))
                }
                return
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                guard let self else { return }
                if let timedOut = self.lock.withLock({ $0.pending.removeValue(forKey: id) }) {
                    timedOut.resume(throwing: MCPInspectorError.timedOut(method))
                }
            }
        }
    }

    func capturedStdoutPollutants() -> [String] {
        lock.withLock { $0.stdoutPollutants }
    }

    func close(reason: String = "Disconnected by user") {
        let (writer, pending): (FileHandle?, [CheckedContinuation<Data, any Error>]) = lock.withLock { state in
            guard !state.isClosed else { return (nil, []) }
            state.isClosed = true
            let writer = state.stdinWriter
            state.stdinWriter = nil
            let pendingItems = Array(state.pending.values)
            state.pending.removeAll()
            return (writer, pendingItems)
        }

        try? writer?.close()
        processHandle.terminateGracefully(killAfterSeconds: 0.4)
        for cont in pending {
            cont.resume(throwing: MCPInspectorError.connectionClosed(reason))
        }
    }

    private func startStdoutLoop() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var buffer = Data()
            while true {
                let chunk = self.stdoutReader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let lineData = buffer.subdata(in: 0..<nl)
                    buffer.removeSubrange(0...nl)
                    self.handleStdoutFrame(lineData)
                }
            }
            if !buffer.isEmpty {
                self.handleStdoutFrame(buffer)
            }
            try? self.stdoutReader.close()
            self.close(reason: "Server process exited.")
        }
    }

    private func handleStdoutFrame(_ data: Data) {
        guard !data.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Non-JSON text accidentally printed to stdout: surface it safely in stderr/console log.
            // swiftlint:disable:next optional_data_string_conversion
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                let redacted = redactor.redact(text)
                lock.withLock { state in
                    if state.stdoutPollutants.count < 50 {
                        state.stdoutPollutants.append(redacted)
                    }
                }
                onStderrLine("[stdout non-JSON] \(redacted)")
            }
            return
        }

        if let id = JSONRPCHelper.extractID(obj["id"]) {
            if let cont = lock.withLock({ $0.pending.removeValue(forKey: id) }) {
                cont.resume(returning: data)
            }
        } else {
            // swiftlint:disable:next optional_data_string_conversion
            let raw = String(decoding: data, as: UTF8.self)
            onNotification(redactor.redact(raw))
        }
    }

    private func startStderrLoop() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            var buffer = Data()
            while true {
                let chunk = self.stderrReader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let lineData = buffer.subdata(in: 0..<nl)
                    buffer.removeSubrange(0...nl)
                    // swiftlint:disable:next optional_data_string_conversion
                    let text = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        self.onStderrLine(self.redactor.redact(text))
                    }
                }
            }
            if !buffer.isEmpty {
                // swiftlint:disable:next optional_data_string_conversion
                let tail = String(decoding: buffer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !tail.isEmpty {
                    self.onStderrLine(self.redactor.redact(tail))
                }
            }
            try? self.stderrReader.close()
        }
    }
}
