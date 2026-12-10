import Foundation

public struct InspectorCallHistoryItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let toolName: String
    public let argumentsJSON: String
    public let latencyMs: Double
    public let succeeded: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        toolName: String,
        argumentsJSON: String,
        latencyMs: Double,
        succeeded: Bool
    ) {
        self.id = id
        self.timestamp = timestamp
        self.toolName = toolName
        self.argumentsJSON = argumentsJSON
        self.latencyMs = latencyMs
        self.succeeded = succeeded
    }
}

extension MCPInspectorSession {
    public func listResourceTemplates() async throws -> [InspectorResourceTemplate] {
        if isDemoMode { return InspectorDemoSimulator.resourceTemplates() }
        let result = try await sendRPC(method: "resources/templates/list", params: [:])
        return InspectorSchemaParser.decodeResourceTemplates(from: result, redactor: redactor)
    }

    /// Sends a standard MCP `ping` request and returns round-trip latency in milliseconds.
    public func ping() async throws -> Double {
        let start = Date()
        if isDemoMode {
            appendWire(direction: .sent, method: "ping", summary: "ping", payload: "{}")
            appendWire(direction: .received, method: "ping", summary: "pong (demo)", payload: "{}")
            return max(1.0, Date().timeIntervalSince(start) * 1_000.0)
        }
        _ = try await sendRPC(method: "ping", params: [:])
        return Date().timeIntervalSince(start) * 1_000.0
    }

    /// Sends MCP `logging/setLevel` to adjust a live server's diagnostic log verbosity.
    public func setLoggingLevel(_ level: String) async throws {
        if isDemoMode {
            appendWire(
                direction: .sent,
                method: "logging/setLevel",
                summary: "logging/setLevel (\(level))",
                payload: #"{"level":"\#(level)"}"#
            )
            appendWire(direction: .received, method: "logging/setLevel", summary: "Log level updated", payload: "{}")
            return
        }
        _ = try await sendRPC(method: "logging/setLevel", params: ["level": level])
    }

    /// Sends an arbitrary JSON-RPC 2.0 method and JSON params object directly to the connected MCP server.
    public func sendCustomRPC(method: String, paramsJSON: String) async throws -> InspectorExecutionResult {
        let cleanMethod = method.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMethod.isEmpty else {
            throw MCPInspectorError.invalidArguments("Enter a JSON-RPC method name (e.g., ping, tools/list).")
        }
        let trimmed = paramsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        let params: [String: Any]
        if trimmed.isEmpty {
            params = [:]
        } else {
            let data = Data(trimmed.utf8)
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw MCPInspectorError.invalidArguments("Params must be a valid JSON object (e.g. {}).")
            }
            params = parsed
        }

        let start = Date()
        let result: [String: Any]
        if isDemoMode {
            appendWire(
                direction: .sent,
                method: cleanMethod,
                summary: "custom \(cleanMethod)",
                payload: InspectorSchemaParser.prettyJSON(from: params)
            )
            result = ["demo": true, "echoMethod": cleanMethod, "echoParams": params]
            appendWire(
                direction: .received,
                method: cleanMethod,
                summary: "Result for \(cleanMethod)",
                payload: InspectorSchemaParser.prettyJSON(from: result)
            )
        } else {
            result = try await sendRPC(method: cleanMethod, params: params)
        }
        return makeExecutionResult(from: result, startTime: start)
    }
}
