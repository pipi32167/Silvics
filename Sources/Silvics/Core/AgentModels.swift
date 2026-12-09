import Foundation

/// 工具参数里用到的 JSON 值。
///
/// 工具 schema 要交给三种协议族拼报文，又要能单测断言，所以用值类型表达：
/// 可 `Equatable`，也能一键转回 `[String: Any]` 交给 `JSONSerialization`。
indirect enum AgentJSON: Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([AgentJSON])
    case object([String: AgentJSON])

    /// 转成 `JSONSerialization` 认的类型。
    var rawValue: Any {
        switch self {
        case .string(let value): return value
        case .number(let value): return value
        case .bool(let value): return value
        case .array(let value): return value.map { $0.rawValue }
        case .object(let value): return value.mapValues { $0.rawValue }
        }
    }

    /// 一个参数：`{"type":"string","description":"…"}`。
    static func parameter(_ type: String, _ description: String) -> AgentJSON {
        .object(["type": .string(type), "description": .string(description)])
    }

    /// 一组参数：`{"type":"object","properties":{…},"required":[…]}`。
    static func schema(properties: [String: AgentJSON], required: [String] = []) -> AgentJSON {
        var object: [String: AgentJSON] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty { object["required"] = .array(required.map(AgentJSON.string)) }
        return .object(object)
    }
}

/// 一个工具的自述。`parametersSchema` 是 JSON Schema，拼请求时原样塞进报文。
struct AgentToolDefinition: Equatable {
    var name: String
    var description: String
    var parametersSchema: AgentJSON

    init(name: String, description: String, parametersSchema: AgentJSON = .schema(properties: [:])) {
        self.name = name
        self.description = description
        self.parametersSchema = parametersSchema
    }
}

/// 模型要求调用的一次工具。
struct AgentToolCall: Equatable, Identifiable {
    /// 协议族给的 id。Gemini 不给 id，解析时按 `parts` 顺序合成一个。
    var id: String
    var name: String
    /// 参数原文（JSON 字符串）。三种协议族最后都归一成它。
    var argumentsJSON: String

    init(id: String, name: String, argumentsJSON: String = "{}") {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
    }

    /// 解析后的参数。坏 JSON 当空参数，交给工具自己报「缺参数」，这里不抛错。
    func parsedArguments() -> [String: Any] {
        guard let data = argumentsJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }
}

/// Agent 对话里的一条消息。
///
/// 与 `ChatMessage` 分开：`ChatMessage` 只有 role + content，是问答历史与冲突合并的格式，
/// 它的报文形状不能变。带工具调用的多轮对话需要额外的 `tool_calls` 与 `tool_call_id`。
struct AgentChatMessage: Equatable {
    enum Role: String {
        case system
        case user
        case assistant
        case tool
    }

    var role: Role
    var content: String
    /// assistant 这一轮要求的工具调用。
    var toolCalls: [AgentToolCall]
    /// `tool` 消息回的是哪一次调用。OpenAI / Anthropic 靠它对上。
    var toolCallID: String?
    /// `tool` 消息对应的工具名。Gemini 按名字对上，没有 id。
    var name: String?

    init(
        role: Role,
        content: String = "",
        toolCalls: [AgentToolCall] = [],
        toolCallID: String? = nil,
        name: String? = nil
    ) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.name = name
    }

    static func system(_ content: String) -> AgentChatMessage {
        AgentChatMessage(role: .system, content: content)
    }

    static func user(_ content: String) -> AgentChatMessage {
        AgentChatMessage(role: .user, content: content)
    }

    static func assistant(_ content: String = "", toolCalls: [AgentToolCall] = []) -> AgentChatMessage {
        AgentChatMessage(role: .assistant, content: content, toolCalls: toolCalls)
    }

    static func tool(toolCallID: String, name: String, content: String) -> AgentChatMessage {
        AgentChatMessage(role: .tool, content: content, toolCallID: toolCallID, name: name)
    }

    /// 问答报文转过来。`ChatMessage` 只有 role + content，工具字段留空。
    /// 未知 role 当 user：宁可多当一句用户话，也不要静默丢掉。
    init(_ message: ChatMessage) {
        switch message.role {
        case "system": self.init(role: .system, content: message.content)
        case "assistant": self.init(role: .assistant, content: message.content)
        default: self.init(role: .user, content: message.content)
        }
    }
}

/// 模型的一次回复：说了什么 + 要求调用哪些工具。
struct AgentTurnResponse: Equatable {
    var content: String
    var toolCalls: [AgentToolCall]
    /// 协议族各自的结束原因（`stop` / `end_turn` / `STOP` …）。只给日志与界面看。
    var finishReason: String?

    init(content: String = "", toolCalls: [AgentToolCall] = [], finishReason: String? = nil) {
        self.content = content
        self.toolCalls = toolCalls
        self.finishReason = finishReason
    }
}
