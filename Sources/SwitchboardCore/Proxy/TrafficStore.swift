import Darwin
import Foundation

/// Aggregate metrics computed across captured MCP traffic events.
public struct TrafficSummary: Sendable, Equatable {
    public let totalEvents: Int
    public let errorCount: Int
    public let totalEstimatedTokens: Int
    public let averageLatencyMs: Double
    public let tokensByServer: [String: Int]

    public init(
        totalEvents: Int,
        errorCount: Int,
        totalEstimatedTokens: Int,
        averageLatencyMs: Double,
        tokensByServer: [String: Int]
    ) {
        self.totalEvents = totalEvents
        self.errorCount = errorCount
        self.totalEstimatedTokens = totalEstimatedTokens
        self.averageLatencyMs = averageLatencyMs
        self.tokensByServer = tokensByServer
    }
}

/// Persists and reads redacted MCP JSON-RPC traffic events as `0600` JSONL.
/// Uses POSIX `O_APPEND` + `flock(LOCK_EX)` for cross-process write safety across concurrent proxies
/// and enforces bounded file rotation.
public actor TrafficStore {
    nonisolated public let logURL: URL
    private let maxRetainedEvents: Int
    public static let maxLogBytes: UInt64 = 8 * 1_024 * 1_024 // 8 MB rotation cap

    public init(storageRoot: URL, maxRetainedEvents: Int = 2_000) {
        self.logURL = storageRoot.appendingPathComponent("traffic.jsonl")
        self.maxRetainedEvents = maxRetainedEvents
    }

    public init(logURL: URL, maxRetainedEvents: Int = 2_000) {
        self.logURL = logURL
        self.maxRetainedEvents = maxRetainedEvents
    }

    /// Appends a single already-redacted event safely across processes under `flock`.
    public func append(_ event: TrafficEvent) throws {
        try Self.appendSynchronously(
            event,
            to: logURL,
            maxBytes: Self.maxLogBytes,
            retainLines: maxRetainedEvents
        )
    }

    /// Cross-process safe synchronous append using `O_APPEND` + `flock` with `0600` permissions
    /// and in-place lock-held compaction when the log exceeds `maxLogBytes`.
    public static func appendSynchronously(
        _ event: TrafficEvent,
        to logURL: URL,
        maxBytes: UInt64 = maxLogBytes,
        retainLines: Int = 2_000
    ) throws {
        try SecureFileIO.ensurePrivateDirectory(logURL.deletingLastPathComponent())

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var lineData = try encoder.encode(event)
        lineData.append(0x0A)

        let fd = open(logURL.path, O_RDWR | O_CREAT | O_APPEND | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            throw ConfigStoreError.encodingFailed("Failed opening traffic log at \(logURL.path): errno \(errno)")
        }
        defer {
            flock(fd, LOCK_UN)
            close(fd)
        }
        flock(fd, LOCK_EX)
        fchmod(fd, S_IRUSR | S_IWUSR)

        try writeAll(fd: fd, data: lineData)

        var statBuf = stat()
        if fstat(fd, &statBuf) == 0, UInt64(max(0, statBuf.st_size)) > maxBytes {
            compactInPlace(fd: fd, logURL: logURL, retainLines: retainLines, byteBudget: max(1_024, maxBytes / 2))
        }
    }

    private static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var remaining = rawBuffer.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written <= 0 {
                    throw ConfigStoreError.encodingFailed("Write to traffic log failed: errno \(errno)")
                }
                remaining -= written
                offset += written
            }
        }
    }

    private static func compactInPlace(fd: Int32, logURL: URL, retainLines: Int, byteBudget: UInt64) {
        guard let content = try? String(contentsOf: logURL, encoding: .utf8) else { return }
        var keptLines = Array(content.split(separator: "\n").suffix(retainLines))
        while keptLines.count > 1,
              UInt64(keptLines.reduce(0) { $0 + $1.utf8.count + 1 }) > byteBudget {
            keptLines.removeFirst()
        }
        let kept = keptLines.joined(separator: "\n") + "\n"
        guard let keptData = kept.data(using: .utf8) else { return }
        if ftruncate(fd, 0) == 0 {
            _ = lseek(fd, 0, SEEK_SET)
            try? writeAll(fd: fd, data: keptData)
        }
    }

    /// Returns a lightweight modification stamp `(mtime, fileSize)` so polling avoids re-parsing unchanged files.
    public func fileStamp() -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
              let mod = attrs[.modificationDate] as? Date,
              let size = attrs[.size] as? NSNumber else {
            return nil
        }
        return "\(mod.timeIntervalSince1970)-\(size.uint64Value)"
    }

    /// Loads recent traffic events, newest first.
    public func loadEvents(limit: Int = 500) -> [TrafficEvent] {
        guard let data = try? Data(contentsOf: logURL),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let lines = content.split(separator: "\n")
        let slice = lines.suffix(min(limit, maxRetainedEvents))
        var events: [TrafficEvent] = []
        events.reserveCapacity(slice.count)

        for line in slice {
            if let lineData = line.data(using: .utf8),
               let decoded = try? decoder.decode(TrafficEvent.self, from: lineData) {
                events.append(decoded)
            }
        }
        return events.sorted { $0.timestamp > $1.timestamp }
    }

    /// Clears all recorded traffic events safely under `flock`.
    public func clear() throws {
        guard FileManager.default.fileExists(atPath: logURL.path) else { return }
        let fd = open(logURL.path, O_WRONLY | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        if fd >= 0 {
            flock(fd, LOCK_EX)
            _ = ftruncate(fd, 0)
            flock(fd, LOCK_UN)
            close(fd)
        } else {
            try FileManager.default.removeItem(at: logURL)
        }
    }

    /// Exports redacted events as pretty-printed JSON for sharing/debugging.
    public func exportRedactedJSON(events: [TrafficEvent], redactor: SecretRedactor) throws -> Data {
        let sanitized = events.map { event in
            TrafficEvent(
                id: event.id,
                timestamp: event.timestamp,
                serverName: event.serverName,
                direction: event.direction,
                method: event.method,
                jsonRPCID: event.jsonRPCID,
                latencyMs: event.latencyMs,
                estimatedTokens: event.estimatedTokens,
                isError: event.isError,
                redactedPayload: redactor.redact(event.redactedPayload)
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(sanitized)
    }

    public static func summarize(_ events: [TrafficEvent]) -> TrafficSummary {
        var totalTokens = 0
        var errorCount = 0
        var latencies: [Double] = []
        var byServer: [String: Int] = [:]

        for event in events {
            totalTokens += event.estimatedTokens
            if event.isError { errorCount += 1 }
            if let latency = event.latencyMs { latencies.append(latency) }
            byServer[event.serverName, default: 0] += event.estimatedTokens
        }

        let avgLatency = latencies.isEmpty ? 0 : latencies.reduce(0, +) / Double(latencies.count)
        return TrafficSummary(
            totalEvents: events.count,
            errorCount: errorCount,
            totalEstimatedTokens: totalTokens,
            averageLatencyMs: avgLatency,
            tokensByServer: byServer
        )
    }
}
