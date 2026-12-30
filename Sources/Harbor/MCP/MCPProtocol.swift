import Foundation

enum JSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        if case .int(let value) = self { return value }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
            return
        }
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
            return
        }
        if let value = try? container.decode(Int.self) {
            self = .int(value)
            return
        }
        if let value = try? container.decode(Double.self) {
            self = .double(value)
            return
        }
        if let value = try? container.decode(String.self) {
            self = .string(value)
            return
        }
        if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
            return
        }
        if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
            return
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Value is not valid JSON"
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .int(let value):
            try container.encode(value)
        case .double(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }
}

extension JSONValue: ExpressibleByNilLiteral {
    init(nilLiteral: ()) {
        self = .null
    }
}

extension JSONValue: ExpressibleByBooleanLiteral {
    init(booleanLiteral value: Bool) {
        self = .bool(value)
    }
}

extension JSONValue: ExpressibleByIntegerLiteral {
    init(integerLiteral value: Int) {
        self = .int(value)
    }
}

extension JSONValue: ExpressibleByStringLiteral {
    init(stringLiteral value: String) {
        self = .string(value)
    }
}

extension JSONValue: ExpressibleByArrayLiteral {
    init(arrayLiteral elements: JSONValue...) {
        self = .array(elements)
    }
}

extension JSONValue: ExpressibleByDictionaryLiteral {
    init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(uniqueKeysWithValues: elements))
    }
}

struct MCPTool: Sendable {
    var name: String
    var description: String
    var inputSchema: JSONValue
    var readOnly: Bool = false
    var destructive: Bool = false
}

struct MCPToolError: Error, Equatable {
    var message: String
    init(_ message: String) {
        self.message = message
    }
}

struct MCPServer {
    private let name: String
    private let version: String
    private let instructions: String
    private let tools: [MCPTool]
    private let call: (_ tool: String, _ arguments: [String: JSONValue]) throws -> JSONValue

    init(
        name: String,
        version: String,
        instructions: String,
        tools: [MCPTool],
        call: @escaping (_ tool: String, _ arguments: [String: JSONValue]) throws -> JSONValue
    ) {
        self.name = name
        self.version = version
        self.instructions = instructions
        self.tools = tools
        self.call = call
    }

    func handle(line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return nil
        }

        let parsed: JSONValue
        do {
            parsed = try JSONDecoder().decode(JSONValue.self, from: Data(trimmed.utf8))
        } catch {
            return encode(rpcError(id: .null, code: -32700, message: "Parse error"))
        }

        guard let object = parsed.objectValue else {
            return encode(rpcError(id: .null, code: -32600, message: "Invalid Request"))
        }

        if object["method"] == nil, object["result"] != nil || object["error"] != nil {
            return nil
        }

        let idValue = object["id"]
        let echoedID: JSONValue
        if let idValue {
            guard isValidID(idValue) else {
                return encode(rpcError(id: .null, code: -32600, message: "Invalid Request"))
            }
            echoedID = idValue
        } else {
            echoedID = .null
        }

        guard object["jsonrpc"]?.stringValue == "2.0",
              let method = object["method"]?.stringValue
        else {
            return encode(rpcError(id: echoedID, code: -32600, message: "Invalid Request"))
        }

        if let params = object["params"], params != .null, params.objectValue == nil, params.arrayValue == nil {
            return encode(rpcError(id: echoedID, code: -32600, message: "Invalid Request"))
        }

        if idValue == nil {
            return nil
        }

        let params = object["params"]?.objectValue ?? [:]
        switch method {
        case "initialize":
            return encode(rpcResult(id: echoedID, result: initializeResult(params: params)))
        case "ping":
            return encode(rpcResult(id: echoedID, result: [:]))
        case "tools/list":
            return encode(rpcResult(id: echoedID, result: ["tools": .array(tools.map(toolJSON))]))
        case "tools/call":
            return encode(handleToolsCall(id: echoedID, params: params))
        default:
            return encode(rpcError(id: echoedID, code: -32601, message: "Method not found"))
        }
    }

    func run() {
        while let line = readLine() {
            if let response = handle(line: line) {
                FileHandle.standardOutput.write(Data((response + "\n").utf8))
                try? FileHandle.standardOutput.synchronize()
            }
        }
    }

    private func initializeResult(params: [String: JSONValue]) -> JSONValue {
        let requested = params["protocolVersion"]?.stringValue
        let supported = ["2024-11-05", "2025-03-26", "2025-06-18"]
        let protocolVersion = requested.flatMap { supported.contains($0) ? $0 : nil } ?? "2025-06-18"
        return [
            "protocolVersion": .string(protocolVersion),
            "capabilities": ["tools": [:]],
            "serverInfo": [
                "name": .string(name),
                "version": .string(version),
            ],
            "instructions": .string(instructions),
        ]
    }

    private func toolJSON(_ tool: MCPTool) -> JSONValue {
        [
            "name": .string(tool.name),
            "description": .string(tool.description),
            "inputSchema": tool.inputSchema,
            "annotations": [
                "readOnlyHint": .bool(tool.readOnly),
                "destructiveHint": .bool(tool.destructive),
                "openWorldHint": false,
            ],
        ]
    }

    private func handleToolsCall(id: JSONValue, params: [String: JSONValue]) -> JSONValue {
        guard let toolName = params["name"]?.stringValue else {
            return rpcError(id: id, code: -32602, message: "Invalid params")
        }
        guard let tool = tools.first(where: { $0.name == toolName }) else {
            return rpcError(id: id, code: -32602, message: "Unknown tool: \(toolName)")
        }

        let arguments: [String: JSONValue]
        if let rawArguments = params["arguments"] {
            guard let object = rawArguments.objectValue else {
                return rpcError(id: id, code: -32602, message: "Invalid params")
            }
            arguments = object
        } else {
            arguments = [:]
        }

        if let message = validate(arguments: arguments, schema: tool.inputSchema) {
            return rpcResult(id: id, result: toolErrorResult(message))
        }

        do {
            let value = try call(toolName, arguments)
            return rpcResult(id: id, result: successResult(value))
        } catch let error as MCPToolError {
            return rpcResult(id: id, result: toolErrorResult(error.message))
        } catch {
            return rpcResult(id: id, result: toolErrorResult(error.localizedDescription))
        }
    }

    private func validate(arguments: [String: JSONValue], schema: JSONValue) -> String? {
        let schemaObject = schema.objectValue ?? [:]
        let properties = schemaObject["properties"]?.objectValue ?? [:]
        let required = schemaObject["required"]?.arrayValue?.compactMap(\.stringValue) ?? []

        for key in arguments.keys.sorted() where properties[key] == nil {
            return "Unknown argument: \(key)"
        }
        for key in required where arguments[key] == nil {
            return "Missing required argument: \(key)"
        }
        for key in arguments.keys.sorted() {
            guard let value = arguments[key], let property = properties[key]?.objectValue else {
                return "Argument \(key) has the wrong type"
            }
            guard let typeName = property["type"]?.stringValue, matches(value, type: typeName) else {
                return "Argument \(key) has the wrong type"
            }
            if let allowed = property["enum"]?.arrayValue, !allowed.contains(value) {
                return "Argument \(key) is not in the allowed enum"
            }
        }
        return nil
    }

    private func matches(_ value: JSONValue, type: String) -> Bool {
        switch type {
        case "string":
            return value.stringValue != nil
        case "boolean":
            return value.boolValue != nil
        case "integer":
            return value.intValue != nil
        default:
            return false
        }
    }

    private func successResult(_ value: JSONValue) -> JSONValue {
        var result: [String: JSONValue] = [
            "content": [
                [
                    "type": "text",
                    "text": .string(encodeJSON(value)),
                ]
            ],
            "isError": false,
        ]
        if case .object = value {
            result["structuredContent"] = value
        }
        return .object(result)
    }

    private func toolErrorResult(_ message: String) -> JSONValue {
        [
            "content": [
                [
                    "type": "text",
                    "text": .string(message),
                ]
            ],
            "isError": true,
        ]
    }

    private func rpcResult(id: JSONValue, result: JSONValue) -> JSONValue {
        [
            "jsonrpc": "2.0",
            "id": id,
            "result": result,
        ]
    }

    private func rpcError(id: JSONValue, code: Int, message: String) -> JSONValue {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": .int(code),
                "message": .string(message),
            ],
        ]
    }

    private func isValidID(_ value: JSONValue) -> Bool {
        value.stringValue != nil || value.intValue != nil
    }

    private func encode(_ value: JSONValue) -> String {
        encodeJSON(value)
    }

    private func encodeJSON(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data("null".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
