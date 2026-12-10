import Foundation

/// Pure JSON Schema parser and MCP response decoder for the interactive Inspector.
public enum InspectorSchemaParser {
    /// Parses a tool's `inputSchema` object into sorted form fields (required first, then alphabetical).
    public static func parseFields(from schema: [String: Any]?) -> [InspectorSchemaField] {
        guard let schema, let properties = schema["properties"] as? [String: [String: Any]] else {
            return []
        }
        let requiredSet = Set((schema["required"] as? [String]) ?? [])
        return properties.map { name, prop in
            let fieldType = resolveFieldType(from: prop)
            let description = (prop["description"] as? String) ?? ""
            let defaultStr = stringifyDefault(prop["default"])
            return InspectorSchemaField(
                name: name,
                type: fieldType,
                description: description,
                isRequired: requiredSet.contains(name),
                defaultValue: defaultStr
            )
        }.sorted { lhs, rhs in
            if lhs.isRequired != rhs.isRequired {
                return lhs.isRequired
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func resolveFieldType(from prop: [String: Any]) -> InspectorSchemaField.FieldType {
        if let enumValues = prop["enum"] as? [Any], !enumValues.isEmpty {
            let choices = enumValues.map { "\($0)" }
            return .enumChoice(choices)
        }
        let rawType: String?
        if let single = prop["type"] as? String {
            rawType = single
        } else if let multi = prop["type"] as? [String] {
            rawType = multi.first { $0 != "null" }
        } else {
            rawType = nil
        }

        switch rawType {
        case "integer": return .integer
        case "number": return .number
        case "boolean": return .boolean
        case "object", "array": return .json
        default: return .string
        }
    }

    private static func stringifyDefault(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let str = value as? String { return str }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            return num.stringValue
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) {
            // swiftlint:disable:next optional_data_string_conversion
            return String(decoding: data, as: UTF8.self)
        }
        return nil
    }

    /// Builds a JSON object string from Inspector form values, validating required & typed fields.
    public static func buildArgumentsJSON(
        fields: [InspectorSchemaField],
        values: [String: String]
    ) throws -> String {
        var result: [String: Any] = [:]
        for field in fields {
            let raw = (values[field.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty {
                if field.isRequired {
                    throw MCPInspectorError.invalidArguments("Required argument '\(field.name)' cannot be empty.")
                }
                continue
            }
            result[field.name] = try coerceValue(raw, for: field)
        }
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: data, as: UTF8.self)
    }

    private static func coerceValue(_ raw: String, for field: InspectorSchemaField) throws -> Any {
        switch field.type {
        case .string, .enumChoice:
            return raw
        case .integer:
            guard let intVal = Int(raw) else {
                throw MCPInspectorError.invalidArguments("Argument '\(field.name)' expects an integer (got '\(raw)').")
            }
            return intVal
        case .number:
            guard let dblVal = Double(raw) else {
                throw MCPInspectorError.invalidArguments("Argument '\(field.name)' expects a number (got '\(raw)').")
            }
            return dblVal
        case .boolean:
            let lowered = raw.lowercased()
            if lowered == "true" || lowered == "1" { return true }
            if lowered == "false" || lowered == "0" { return false }
            throw MCPInspectorError.invalidArguments("Argument '\(field.name)' expects true or false.")
        case .json:
            let data = Data(raw.utf8)
            guard let parsed = try? JSONSerialization.jsonObject(with: data) else {
                throw MCPInspectorError.invalidArguments("Argument '\(field.name)' must be valid JSON.")
            }
            return parsed
        }
    }

    /// Pretty-prints any JSON object or falls back cleanly to raw text.
    public static func prettyJSON(from object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ) else {
            return "\(object)"
        }
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: data, as: UTF8.self)
    }

    /// Decodes MCP `tools/list` response into sorted `InspectorTool` values.
    public static func decodeTools(from result: [String: Any], redactor: SecretRedactor) -> [InspectorTool] {
        let rawTools = (result["tools"] as? [[String: Any]]) ?? []
        return rawTools.compactMap { dict -> InspectorTool? in
            guard let name = dict["name"] as? String else { return nil }
            let desc = redactor.redact((dict["description"] as? String) ?? "")
            let schema = dict["inputSchema"] as? [String: Any]
            let schemaJSON = schema.map { prettyJSON(from: $0) } ?? "{}"
            let fields = parseFields(from: schema)
            let tokens = TokenEstimator.estimateTokens(forJSONObject: dict)
            return InspectorTool(
                name: name,
                description: desc,
                estimatedTokens: tokens,
                inputSchemaJSON: redactor.redact(schemaJSON),
                fields: fields
            )
        }
    }

    /// Decodes MCP `resources/list` response into `InspectorResource` values.
    public static func decodeResources(from result: [String: Any], redactor: SecretRedactor) -> [InspectorResource] {
        let raw = (result["resources"] as? [[String: Any]]) ?? []
        return raw.compactMap { dict -> InspectorResource? in
            guard let uri = dict["uri"] as? String else { return nil }
            let name = redactor.redact((dict["name"] as? String) ?? uri)
            let desc = redactor.redact((dict["description"] as? String) ?? "")
            let mime = dict["mimeType"] as? String
            return InspectorResource(uri: redactor.redact(uri), name: name, description: desc, mimeType: mime)
        }
    }

    /// Decodes MCP `resources/templates/list` response into `InspectorResourceTemplate` values.
    public static func decodeResourceTemplates(
        from result: [String: Any],
        redactor: SecretRedactor
    ) -> [InspectorResourceTemplate] {
        let raw = (result["resourceTemplates"] as? [[String: Any]]) ?? []
        return raw.compactMap { dict -> InspectorResourceTemplate? in
            guard let tmpl = dict["uriTemplate"] as? String else { return nil }
            let name = redactor.redact((dict["name"] as? String) ?? tmpl)
            let desc = redactor.redact((dict["description"] as? String) ?? "")
            let mime = dict["mimeType"] as? String
            return InspectorResourceTemplate(
                uriTemplate: redactor.redact(tmpl),
                name: name,
                description: desc,
                mimeType: mime
            )
        }
    }

    /// Decodes MCP `prompts/list` response into `InspectorPrompt` values.
    public static func decodePrompts(from result: [String: Any], redactor: SecretRedactor) -> [InspectorPrompt] {
        let raw = (result["prompts"] as? [[String: Any]]) ?? []
        return raw.compactMap { dict -> InspectorPrompt? in
            guard let name = dict["name"] as? String else { return nil }
            let desc = redactor.redact((dict["description"] as? String) ?? "")
            let rawArgs = (dict["arguments"] as? [[String: Any]]) ?? []
            let args = rawArgs.compactMap { argDict -> InspectorPromptArgument? in
                guard let argName = argDict["name"] as? String else { return nil }
                return InspectorPromptArgument(
                    name: argName,
                    description: redactor.redact((argDict["description"] as? String) ?? ""),
                    required: (argDict["required"] as? Bool) ?? false
                )
            }
            return InspectorPrompt(name: name, description: desc, arguments: args)
        }
    }

    /// Decodes `tools/call`, `resources/read`, or `prompts/get` content blocks with redaction.
    public static func decodeContentBlocks(
        from result: [String: Any],
        redactor: SecretRedactor
    ) -> [InspectorContentBlock] {
        if let content = result["content"] as? [[String: Any]] {
            return content.map { decodeSingleBlock($0, role: nil, redactor: redactor) }
        }
        if let contents = result["contents"] as? [[String: Any]] {
            return contents.map { item in
                let text = (item["text"] as? String).map { redactor.redact($0) }
                let blob = item["blob"] as? String
                return InspectorContentBlock(
                    type: blob != nil ? "blob" : "resource",
                    text: text,
                    mimeType: item["mimeType"] as? String,
                    uri: (item["uri"] as? String).map { redactor.redact($0) },
                    dataBase64: blob
                )
            }
        }
        if let messages = result["messages"] as? [[String: Any]] {
            return messages.map { msg in
                let role = msg["role"] as? String
                if let block = msg["content"] as? [String: Any] {
                    return decodeSingleBlock(block, role: role, redactor: redactor)
                }
                if let text = msg["content"] as? String {
                    return InspectorContentBlock(type: "text", role: role, text: redactor.redact(text))
                }
                return InspectorContentBlock(type: "json", role: role, text: redactor.redact(prettyJSON(from: msg)))
            }
        }
        return [InspectorContentBlock(type: "json", text: redactor.redact(prettyJSON(from: result)))]
    }

    private static func decodeSingleBlock(
        _ dict: [String: Any],
        role: String?,
        redactor: SecretRedactor
    ) -> InspectorContentBlock {
        let type = (dict["type"] as? String) ?? "text"
        let text = (dict["text"] as? String).map { redactor.redact($0) }
        let mime = dict["mimeType"] as? String
        let uri = (dict["uri"] as? String).map { redactor.redact($0) }
        let data = dict["data"] as? String
        if type == "resource", let res = dict["resource"] as? [String: Any] {
            return InspectorContentBlock(
                type: "resource",
                role: role,
                text: (res["text"] as? String).map { redactor.redact($0) },
                mimeType: res["mimeType"] as? String,
                uri: (res["uri"] as? String).map { redactor.redact($0) }
            )
        }
        return InspectorContentBlock(
            type: type,
            role: role,
            text: text,
            mimeType: mime,
            uri: uri,
            dataBase64: data
        )
    }
}
