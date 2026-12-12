import Foundation

/// LLM 调用失败。`message` 直接显示给用户。
struct LLMError: Error, Equatable, LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

struct ChatMessage: Equatable {
    var role: String     // user / assistant / system
    var content: String
}

/// 通用对话请求。三种协议族的请求与响应格式不同，收在这里。
enum ChatClient {

    // MARK: - 请求拼装（可单测，不发网络）

    /// - Parameter stream: 要增量（`stream: true` / `:streamGenerateContent`）。
    ///   默认 false：问答、冲突合并、剪藏、探测这几条用非流式，报文一个字节都不能变。
    static func request(
        config: ProviderConfig,
        key: String,
        messages: [ChatMessage],
        maxTokens: Int = 800,
        temperature: Double = 0,
        stream: Bool = false
    ) -> Result<ProbeRequest, ProviderProbeError> {
        guard let base = config.normalizedBaseURL else { return .failure(.badURL) }
        guard !config.chatModel.isEmpty else { return .failure(.missingModel) }

        switch config.kind {
        case .openAICompatible:
            guard let url = URL(string: base.absoluteString + "/chat/completions") else {
                return .failure(.badURL)
            }
            var body: [String: Any] = [
                "model": config.chatModel,
                "messages": messages.map { ["role": $0.role, "content": $0.content] },
                "max_tokens": maxTokens,
                "temperature": temperature,
            ]
            if stream { body["stream"] = true }
            guard let data = try? JSONSerialization.data(withJSONObject: body) else {
                return .failure(.encoding)
            }
            var headers = ["Content-Type": "application/json"]
            if !key.isEmpty { headers["Authorization"] = "Bearer \(key)" }
            return .success(ProbeRequest(url: url, method: "POST", headers: headers, body: data))

        case .anthropic:
            guard let url = URL(string: base.absoluteString + "/v1/messages") else { return .failure(.badURL) }
            let system = messages.first { $0.role == "system" }?.content
            let conversation = messages.filter { $0.role != "system" }
                .map { ["role": $0.role, "content": $0.content] }
            var body: [String: Any] = [
                "model": config.chatModel,
                "max_tokens": maxTokens,
                "temperature": temperature,
                "messages": conversation,
            ]
            if let system { body["system"] = system }
            if stream { body["stream"] = true }
            guard let data = try? JSONSerialization.data(withJSONObject: body) else {
                return .failure(.encoding)
            }
            var headers = [
                "anthropic-version": "2023-06-01",
                "Content-Type": "application/json",
            ]
            if !key.isEmpty { headers["x-api-key"] = key }
            return .success(ProbeRequest(url: url, method: "POST", headers: headers, body: data))

        case .gemini:
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            // 流式用 `:streamGenerateContent` + `alt=sse`：不指定 alt 时 Gemini 回的是一个
            // JSON 数组而不是 SSE 帧，解析器认不出边界，增量也就到不了界面。
            var raw = base.absoluteString + "/v1beta/models/\(config.chatModel):"
                + (stream ? "streamGenerateContent" : "generateContent")
            if stream { raw += "?alt=sse" }
            if !key.isEmpty { raw += (stream ? "&key=" : "?key=") + encodedKey }
            guard let url = URL(string: raw) else { return .failure(.badURL) }
            let contents = messages.filter { $0.role != "system" }.map { message in
                [
                    "role": message.role == "assistant" ? "model" : "user",
                    "parts": [["text": message.content]],
                ]
            }
            var body: [String: Any] = [
                "contents": contents,
                "generationConfig": ["maxOutputTokens": maxTokens, "temperature": temperature],
            ]
            if let system = messages.first(where: { $0.role == "system" })?.content {
                body["systemInstruction"] = ["parts": [["text": system]]]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: body) else {
                return .failure(.encoding)
            }
            return .success(ProbeRequest(
                url: url, method: "POST", headers: ["Content-Type": "application/json"], body: data
            ))
        }
    }

    // MARK: - 解析响应

    static func parseContent(kind: ProviderKind, data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        switch kind {
        case .openAICompatible:
            guard let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else { return nil }
            return message["content"] as? String

        case .anthropic:
            guard let content = json["content"] as? [[String: Any]] else { return nil }
            let texts = content.compactMap { $0["text"] as? String }
            return texts.isEmpty ? nil : texts.joined()

        case .gemini:
            guard let candidates = json["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { return nil }
            let texts = parts.compactMap { $0["text"] as? String }
            return texts.isEmpty ? nil : texts.joined()
        }
    }

    // MARK: - Agent 请求拼装（带工具，可单测，不发网络）

    /// 带工具定义的一轮对话。与 `request` 分开：后者的报文形状是问答/冲突合并/剪藏
    /// 在用的那份，加了 `tools` 就是另一件事。
    /// - Parameter stream: 同 `request`。带工具的这一轮默认也是非流式（后台复盘在用）。
    static func agentRequest(
        config: ProviderConfig,
        key: String,
        messages: [AgentChatMessage],
        tools: [AgentToolDefinition] = [],
        maxTokens: Int = 1200,
        temperature: Double = 0,
        stream: Bool = false
    ) -> Result<ProbeRequest, ProviderProbeError> {
        guard let base = config.normalizedBaseURL else { return .failure(.badURL) }
        guard !config.chatModel.isEmpty else { return .failure(.missingModel) }

        switch config.kind {
        case .openAICompatible:
            guard let url = URL(string: base.absoluteString + "/chat/completions") else {
                return .failure(.badURL)
            }
            var body: [String: Any] = [
                "model": config.chatModel,
                "messages": messages.map(openAIMessage),
                "max_tokens": maxTokens,
                "temperature": temperature,
            ]
            if !tools.isEmpty {
                body["tools"] = tools.map { tool in
                    [
                        "type": "function",
                        "function": [
                            "name": tool.name,
                            "description": tool.description,
                            "parameters": tool.parametersSchema.rawValue,
                        ],
                    ]
                }
            }
            if stream { body["stream"] = true }
            var headers = ["Content-Type": "application/json"]
            if !key.isEmpty { headers["Authorization"] = "Bearer \(key)" }
            return encode(body, url: url, headers: headers)

        case .anthropic:
            guard let url = URL(string: base.absoluteString + "/v1/messages") else { return .failure(.badURL) }
            var body: [String: Any] = [
                "model": config.chatModel,
                "max_tokens": maxTokens,
                "temperature": temperature,
                "messages": anthropicMessages(messages),
            ]
            if let system = messages.first(where: { $0.role == .system })?.content, !system.isEmpty {
                body["system"] = system
            }
            if !tools.isEmpty {
                body["tools"] = tools.map { tool in
                    [
                        "name": tool.name,
                        "description": tool.description,
                        "input_schema": tool.parametersSchema.rawValue,
                    ]
                }
            }
            if stream { body["stream"] = true }
            var headers = [
                "anthropic-version": "2023-06-01",
                "Content-Type": "application/json",
            ]
            if !key.isEmpty { headers["x-api-key"] = key }
            return encode(body, url: url, headers: headers)

        case .gemini:
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            var raw = base.absoluteString + "/v1beta/models/\(config.chatModel):"
                + (stream ? "streamGenerateContent" : "generateContent")
            if stream { raw += "?alt=sse" }
            if !key.isEmpty { raw += (stream ? "&key=" : "?key=") + encodedKey }
            guard let url = URL(string: raw) else { return .failure(.badURL) }
            var body: [String: Any] = [
                "contents": geminiContents(messages),
                "generationConfig": ["maxOutputTokens": maxTokens, "temperature": temperature],
            ]
            if let system = messages.first(where: { $0.role == .system })?.content, !system.isEmpty {
                body["systemInstruction"] = ["parts": [["text": system]]]
            }
            if !tools.isEmpty {
                body["tools"] = [[
                    "functionDeclarations": tools.map { tool in
                        [
                            "name": tool.name,
                            "description": tool.description,
                            "parameters": geminiSchema(tool.parametersSchema.rawValue),
                        ]
                    },
                ]]
            }
            return encode(body, url: url, headers: ["Content-Type": "application/json"])
        }
    }

    private static func encode(
        _ body: [String: Any],
        url: URL,
        headers: [String: String]
    ) -> Result<ProbeRequest, ProviderProbeError> {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return .failure(.encoding) }
        return .success(ProbeRequest(url: url, method: "POST", headers: headers, body: data))
    }

    /// OpenAI 兼容的一条消息。
    private static func openAIMessage(_ message: AgentChatMessage) -> [String: Any] {
        switch message.role {
        case .tool:
            var out: [String: Any] = [
                "role": "tool",
                "content": message.content,
            ]
            if let id = message.toolCallID { out["tool_call_id"] = id }
            if let name = message.name, !name.isEmpty { out["name"] = name }
            return out

        case .assistant:
            var out: [String: Any] = ["role": "assistant"]
            // 只要求调工具时没有正文。OpenAI 要 `content: null`，写空串有的服务商会当成空回答。
            out["content"] = message.content.isEmpty && !message.toolCalls.isEmpty
                ? NSNull()
                : message.content
            if !message.toolCalls.isEmpty {
                out["tool_calls"] = message.toolCalls.map { call in
                    [
                        "id": call.id,
                        "type": "function",
                        "function": ["name": call.name, "arguments": call.argumentsJSON],
                    ]
                }
            }
            return out

        case .system, .user:
            return ["role": message.role.rawValue, "content": message.content]
        }
    }

    /// Anthropic 的 messages。要求角色交替，所以连续的工具结果并进同一条 user 消息。
    private static func anthropicMessages(_ messages: [AgentChatMessage]) -> [[String: Any]] {
        var conversation: [[String: Any]] = []
        var lastIsToolResult = false

        for message in messages where message.role != .system {
            if message.role == .tool {
                let block: [String: Any] = [
                    "type": "tool_result",
                    "tool_use_id": message.toolCallID ?? "",
                    "content": message.content,
                ]
                if lastIsToolResult, var last = conversation.popLast() {
                    var blocks = last["content"] as? [[String: Any]] ?? []
                    blocks.append(block)
                    last["content"] = blocks
                    conversation.append(last)
                } else {
                    conversation.append(["role": "user", "content": [block]])
                    lastIsToolResult = true
                }
                continue
            }
            lastIsToolResult = false

            if message.role == .assistant {
                var blocks: [[String: Any]] = []
                if !message.content.isEmpty { blocks.append(["type": "text", "text": message.content]) }
                for call in message.toolCalls {
                    blocks.append([
                        "type": "tool_use",
                        "id": call.id,
                        "name": call.name,
                        "input": argumentsObject(call.argumentsJSON),
                    ])
                }
                conversation.append([
                    "role": "assistant",
                    "content": blocks.isEmpty ? [["type": "text", "text": ""]] : blocks,
                ])
            } else {
                conversation.append(["role": "user", "content": message.content])
            }
        }
        return conversation
    }

    /// Gemini 的 contents。工具结果回成 `functionResponse`，模型调用回成 `functionCall`。
    private static func geminiContents(_ messages: [AgentChatMessage]) -> [[String: Any]] {
        var contents: [[String: Any]] = []
        for message in messages where message.role != .system {
            switch message.role {
            case .tool:
                contents.append([
                    "role": "user",
                    "parts": [[
                        "functionResponse": [
                            "name": message.name ?? "",
                            "response": ["content": message.content],
                        ],
                    ]],
                ])

            case .assistant:
                var parts: [[String: Any]] = []
                if !message.content.isEmpty { parts.append(["text": message.content]) }
                for call in message.toolCalls {
                    parts.append([
                        "functionCall": [
                            "name": call.name,
                            "args": argumentsObject(call.argumentsJSON),
                        ],
                    ])
                }
                contents.append(["role": "model", "parts": parts.isEmpty ? [["text": ""]] : parts])

            case .system, .user:
                contents.append(["role": "user", "parts": [["text": message.content]]])
            }
        }
        return contents
    }

    /// 参数原文转对象。坏 JSON 给空对象：宁可让工具报「缺参数」，也不能拼不出报文。
    private static func argumentsObject(_ json: String) -> Any {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
        else { return [:] }
        return object
    }

    /// Gemini 的 `parameters` 沿用 OpenAPI 子集，`type` 要大写（`STRING` / `OBJECT` …）。
    /// 其他协议族要标准 JSON Schema 的小写写法，所以只在这里、只改 `type`。
    static func geminiSchema(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (key, inner) in object {
                if key == "type", let name = inner as? String {
                    out[key] = name.uppercased()
                } else {
                    out[key] = geminiSchema(inner)
                }
            }
            return out
        }
        if let array = value as? [Any] { return array.map(geminiSchema) }
        return value
    }

    // MARK: - 解析 Agent 响应

    static func parseAgentResponse(kind: ProviderKind, data: Data) -> AgentTurnResponse? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        switch kind {
        case .openAICompatible:
            guard let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else { return nil }
            let calls = (message["tool_calls"] as? [[String: Any]] ?? []).compactMap { entry -> AgentToolCall? in
                guard let function = entry["function"] as? [String: Any],
                      let name = function["name"] as? String, !name.isEmpty
                else { return nil }
                return AgentToolCall(
                    id: entry["id"] as? String ?? "call-\(name)",
                    name: name,
                    argumentsJSON: argumentString(function["arguments"])
                )
            }
            let content = message["content"] as? String ?? ""
            guard !content.isEmpty || !calls.isEmpty else { return nil }
            return AgentTurnResponse(
                content: content,
                toolCalls: calls,
                finishReason: choices.first?["finish_reason"] as? String
            )

        case .anthropic:
            guard let blocks = json["content"] as? [[String: Any]] else { return nil }
            var texts: [String] = []
            var calls: [AgentToolCall] = []
            for block in blocks {
                switch block["type"] as? String {
                case "text":
                    if let text = block["text"] as? String { texts.append(text) }
                case "tool_use":
                    guard let id = block["id"] as? String,
                          let name = block["name"] as? String, !name.isEmpty
                    else { continue }
                    calls.append(AgentToolCall(
                        id: id,
                        name: name,
                        argumentsJSON: argumentString(block["input"])
                    ))
                default:
                    continue
                }
            }
            let content = texts.joined()
            guard !content.isEmpty || !calls.isEmpty else { return nil }
            return AgentTurnResponse(
                content: content,
                toolCalls: calls,
                finishReason: json["stop_reason"] as? String
            )

        case .gemini:
            guard let candidates = json["candidates"] as? [[String: Any]],
                  let candidate = candidates.first,
                  let content = candidate["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]]
            else { return nil }
            var texts: [String] = []
            var calls: [AgentToolCall] = []
            for (index, part) in parts.enumerated() {
                if let text = part["text"] as? String, !text.isEmpty {
                    texts.append(text)
                    continue
                }
                guard let call = part["functionCall"] as? [String: Any],
                      let name = call["name"] as? String, !name.isEmpty
                else { continue }
                // Gemini 不给调用 id，按 parts 顺序合成一个，循环里靠它对上结果。
                calls.append(AgentToolCall(
                    id: "gemini-call-\(index)",
                    name: name,
                    argumentsJSON: argumentString(call["args"])
                ))
            }
            let joined = texts.joined()
            guard !joined.isEmpty || !calls.isEmpty else { return nil }
            return AgentTurnResponse(
                content: joined,
                toolCalls: calls,
                finishReason: candidate["finishReason"] as? String
            )
        }
    }

    /// 工具调用参数在三种协议族里有两个形状：OpenAI 给字符串，Anthropic / Gemini 给对象。
    private static func argumentString(_ raw: Any?) -> String {
        switch raw {
        case let text as String:
            return text
        case .some(let object):
            guard let data = try? JSONSerialization.data(withJSONObject: object),
                  let text = String(data: data, encoding: .utf8)
            else { return "{}" }
            return text
        case .none:
            return "{}"
        }
    }

    // MARK: - 发送

    static func complete(
        config: ProviderConfig,
        key: String,
        messages: [ChatMessage],
        maxTokens: Int = 800,
        temperature: Double = 0,
        session: URLSession = .shared
    ) async -> Result<String, LLMError> {
        let built: ProbeRequest
        switch request(config: config, key: key, messages: messages, maxTokens: maxTokens, temperature: temperature) {
        case .success(let value): built = value
        case .failure(let error): return .failure(LLMError(message: error.message))
        }

        switch await send(built, session: session) {
        case .failure(let error):
            return .failure(error)
        case .success(let data):
            guard let text = parseContent(kind: config.kind, data: data), !text.isEmpty else {
                return .failure(LLMError(message: "模型没有返回正文"))
            }
            return .success(text)
        }
    }

    /// 带工具的一轮对话。正文与工具调用可能同时为空（模型什么都没说），那也算失败。
    static func completeAgent(
        config: ProviderConfig,
        key: String,
        messages: [AgentChatMessage],
        tools: [AgentToolDefinition] = [],
        maxTokens: Int = 1200,
        temperature: Double = 0,
        session: URLSession = .shared
    ) async -> Result<AgentTurnResponse, LLMError> {
        let built: ProbeRequest
        switch agentRequest(
            config: config, key: key, messages: messages,
            tools: tools, maxTokens: maxTokens, temperature: temperature
        ) {
        case .success(let value): built = value
        case .failure(let error): return .failure(LLMError(message: error.message))
        }

        switch await send(built, session: session) {
        case .failure(let error):
            return .failure(error)
        case .success(let data):
            guard let turn = parseAgentResponse(kind: config.kind, data: data) else {
                return .failure(LLMError(message: "模型没有返回正文"))
            }
            return .success(turn)
        }
    }

    // MARK: - 流式发送（issue #102 第 3 条）

    /// 普通问答的流式版本。每段正文经 `onText` 交出去，最终仍返回全文。
    ///
    /// 报文与 `complete` 只差 `stream: true`：问答这一路不能因为要动态输出就换一种形状。
    static func completeStreaming(
        config: ProviderConfig,
        key: String,
        messages: [ChatMessage],
        maxTokens: Int = 800,
        temperature: Double = 0,
        transport: ChatStreamTransport = .urlSession,
        onText: @escaping (String) -> Void
    ) async -> Result<String, LLMError> {
        let built: ProbeRequest
        switch request(
            config: config, key: key, messages: messages,
            maxTokens: maxTokens, temperature: temperature, stream: true
        ) {
        case .success(let value): built = value
        case .failure(let error): return .failure(LLMError(message: error.message))
        }

        let result = await stream(built, kind: config.kind, transport: transport) { event in
            if case .text(let piece) = event { onText(piece) }
        }
        switch result {
        case .failure(let error):
            return .failure(error)
        case .success(let turn):
            guard !turn.content.isEmpty else { return .failure(LLMError(message: "模型没有返回正文")) }
            return .success(turn.content)
        }
    }

    /// 带工具的流式一轮对话。增量经 `onEvent` 交出去，最终仍返回一轮完整回复。
    ///
    /// 工具参数可能分十几帧到达，所以「要调工具」与「调用收全」是两件事：
    /// `onEvent` 只报 `toolCallDetected`，完整的 `AgentToolCall` 在收尾后随结果一起给出。
    static func completeAgentStreaming(
        config: ProviderConfig,
        key: String,
        messages: [AgentChatMessage],
        tools: [AgentToolDefinition] = [],
        maxTokens: Int = 1200,
        temperature: Double = 0,
        transport: ChatStreamTransport = .urlSession,
        onEvent: @escaping (ChatStreamEvent) -> Void
    ) async -> Result<AgentTurnResponse, LLMError> {
        let built: ProbeRequest
        switch agentRequest(
            config: config, key: key, messages: messages, tools: tools,
            maxTokens: maxTokens, temperature: temperature, stream: true
        ) {
        case .success(let value): built = value
        case .failure(let error): return .failure(LLMError(message: error.message))
        }

        let result = await stream(built, kind: config.kind, transport: transport, onEvent: onEvent)
        switch result {
        case .failure(let error):
            return .failure(error)
        case .success(let turn):
            guard !turn.content.isEmpty || !turn.toolCalls.isEmpty else {
                return .failure(LLMError(message: "模型没有返回正文"))
            }
            return .success(turn)
        }
    }

    /// 一边收字节一边解析，增量当场交出去（不攒到结尾）。
    ///
    /// 取消、超时、HTTP 错误的报错口径与 `send` 一致：界面上的失败原因不能因为
    /// 走了流式就换一句话。
    private static func stream(
        _ built: ProbeRequest,
        kind: ProviderKind,
        transport: ChatStreamTransport,
        onEvent: @escaping (ChatStreamEvent) -> Void
    ) async -> Result<AgentTurnResponse, LLMError> {
        let status: Int
        let chunks: AsyncThrowingStream<Data, Error>
        do {
            (status, chunks) = try await transport.open(built)
        } catch let error as LLMError {
            return .failure(error)
        } catch let error as URLError where error.code == .timedOut {
            return .failure(LLMError(message: "模型响应超时"))
        } catch let error as URLError where error.code == .cancelled {
            return .failure(LLMError(message: AgentLoop.cancelledMessage))
        } catch {
            if Task.isCancelled { return .failure(LLMError(message: AgentLoop.cancelledMessage)) }
            return .failure(LLMError(message: "请求失败：\(error.localizedDescription)"))
        }

        guard (200..<300).contains(status) else {
            let snippet = await collectText(chunks, limit: 600)
            return .failure(LLMError(
                message: "\(ProviderProbe.explain(status: status))：\(ProviderProbe.errorMessage(from: snippet))"
            ))
        }

        var parser = ChatStreamParser(kind: kind)
        do {
            for try await chunk in chunks {
                for event in parser.consume(chunk) { onEvent(event) }
            }
        } catch let error as URLError where error.code == .timedOut {
            return .failure(LLMError(message: "模型响应超时"))
        } catch let error as URLError where error.code == .cancelled {
            return .failure(LLMError(message: AgentLoop.cancelledMessage))
        } catch {
            if Task.isCancelled || error is CancellationError {
                return .failure(LLMError(message: AgentLoop.cancelledMessage))
            }
            return .failure(LLMError(message: "请求失败：\(error.localizedDescription)"))
        }

        // 停止时 `AsyncBytes` 可能只是把流结束掉（迭代正常退出），不再抛错：
        // 这一处补上取消的判定，半截正文不会被当成回答。
        if Task.isCancelled { return .failure(LLMError(message: AgentLoop.cancelledMessage)) }

        if let message = parser.errorMessage { return .failure(LLMError(message: message)) }
        guard let turn = parser.finish() else { return .failure(LLMError(message: "模型没有返回正文")) }
        return .success(turn)
    }

    /// 把非 2xx 的正文读出来拼一句原因（与 `send` 的 `prefix(600)` 同一口径）。
    private static func collectText(
        _ chunks: AsyncThrowingStream<Data, Error>,
        limit: Int
    ) async -> String {
        var text = ""
        do {
            for try await chunk in chunks {
                text += String(decoding: chunk, as: UTF8.self)
                if text.utf8.count >= limit { break }
            }
        } catch {
            // 读不到正文就按已有片段报：状态码那一句已经是主要信息。
        }
        return String(text.prefix(limit))
    }

    /// 发出去并做 HTTP 状态检查。`complete` 与 `completeAgent` 共用，报错口径一致。
    private static func send(_ built: ProbeRequest, session: URLSession) async -> Result<Data, LLMError> {
        var urlRequest = URLRequest(url: built.url)
        urlRequest.httpMethod = built.method
        urlRequest.httpBody = built.body
        urlRequest.timeoutInterval = 60
        for (field, value) in built.headers {
            urlRequest.setValue(value, forHTTPHeaderField: field)
        }

        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else { return .failure(LLMError(message: "响应格式不对")) }
            guard (200..<300).contains(http.statusCode) else {
                let snippet = String(decoding: data.prefix(600), as: UTF8.self)
                return .failure(LLMError(message: "\(ProviderProbe.explain(status: http.statusCode))：\(ProviderProbe.errorMessage(from: snippet))"))
            }
            return .success(data)
        } catch let error as URLError where error.code == .timedOut {
            return .failure(LLMError(message: "模型响应超时"))
        } catch {
            return .failure(LLMError(message: "请求失败：\(error.localizedDescription)"))
        }
    }
}
