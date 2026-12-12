import Foundation

/// 流式回复的增量事件（issue #102 第 3 条「支持动态输出」）。
enum ChatStreamEvent: Equatable {
    /// 正文增量。已经解码成文字的片段，直接往气泡里追加。
    case text(String)
    /// 这一轮确定要调工具。
    ///
    /// 工具识别出来之前流出来的正文只是预告（「我先查一下笔记」这类），界面要撤掉它，
    /// 等工具跑完再流最终回答。工具参数此时还没收全，收到流末尾才是一完整的调用。
    case toolCallDetected
}

/// 流式通道：发出请求，先回状态码，正文按 SSE 帧陆续到达。
///
/// 收成值类型是为了能注入：单测塞按块喂的实现，零网络；默认实现走 `URLSession.bytes`，
/// 按行切块交出去，解析出来的增量才是一段一段到的，而不是等整段响应。
struct ChatStreamTransport {

    /// 发出请求。状态码先回来，`chunks` 随后按帧到达。
    var open: (ProbeRequest) async throws -> (status: Int, chunks: AsyncThrowingStream<Data, Error>)

    static let urlSession = ChatStreamTransport { built in
        var request = URLRequest(url: built.url)
        request.httpMethod = built.method
        request.httpBody = built.body
        request.timeoutInterval = 60
        for (field, value) in built.headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LLMError(message: "响应格式不对")
        }
        let chunks = AsyncThrowingStream<Data, Error> { continuation in
            let task = Task {
                var line = Data()
                do {
                    for try await byte in bytes {
                        line.append(byte)
                        // 一行就是一个 SSE 帧：攒到换行就交出去，界面不必等整段响应。
                        // 超长的行（一次性返回的整段 JSON）留到 4 KB 再交，免得挨个字节搬。
                        if byte == 0x0A || line.count >= 4096 {
                            continuation.yield(line)
                            line = Data()
                        }
                    }
                    if !line.isEmpty { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (http.statusCode, chunks)
    }
}

/// 一次流式回复的解析器。
///
/// 纯状态机：喂任意切分的字节（可以把一行 SSE、一个多字节汉字从中间切开），产出增量事件；
/// 流结束时给出与非流式 `ChatClient.parseAgentResponse` 同形的一轮回复。
///
/// 三种协议族的帧形状不同，累积规则也不同：
/// - OpenAI 兼容：`delta.content` 是正文碎片，`tool_calls[].function.arguments` 是**字符串碎片**，
///   服务商按任意长度切，必须按 `index` 拼回去。
/// - Anthropic：`content_block_delta` 里 `text_delta` / `input_json_delta.partial_json`，
///   同样按 `index` 拼。
/// - Gemini：`candidates[].content.parts[]` 每帧给整块文本或整个 `functionCall`，
///   参数是对象，按 part 顺序合成 id（与非流式解析同一条规则）。
///
/// 服务商忽略 `stream: true`、直接回整段 JSON 时（没有 `data:` 帧），收尾退回
/// `ChatClient.parseAgentResponse`：流式与不流式的结果形状一致，界面不用分岔。
struct ChatStreamParser {

    let kind: ProviderKind

    /// 还没凑成整行的字节。
    private var pending = Data()
    /// 出现过 `data:` 帧。没有就是服务商忽略了 `stream`，收尾按整段响应解析。
    private var sawFrame = false
    /// 还没确认是 SSE 时留下的整段正文，给上面那条退路用。
    private var raw = Data()

    private var text = ""
    private var finishReason: String?
    /// 出现过的工具调用下标，收尾按这个顺序给出调用（一次响应里可以有多个）。
    private var order: [Int] = []
    private var calls: [Int: PartialCall] = [:]
    /// 这一轮已经报过「要调工具」。撤正文只需要一次，多个调用同属一轮。
    private var reportedToolCall = false

    /// 帧里的错误（Anthropic 的 `error` 事件、OpenAI / Gemini 的 `error` 字段）。
    /// 有值时 `ChatClient` 直接按失败返回，不把半截正文当成回答。
    private(set) var errorMessage: String?

    /// 一个还没收全的工具调用。
    private struct PartialCall {
        var id = ""
        var name = ""
        /// OpenAI / Anthropic 的 JSON 字符串碎片拼起来的原文。
        var arguments = ""
        /// Gemini 的分块对象参数，收尾转成 JSON 字符串。
        var objectArguments: [String: Any] = [:]
    }

    init(kind: ProviderKind) {
        self.kind = kind
    }

    // MARK: - 喂字节

    /// 吃掉一段字节，返回这一段解析出来的增量。
    ///
    /// 一个字节块里可能有半行、整数行或几行半，所以只处理完整的行，余下的留在 `pending`。
    mutating func consume(_ chunk: Data) -> [ChatStreamEvent] {
        if !sawFrame { raw.append(chunk) }
        pending.append(chunk)

        var events: [ChatStreamEvent] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            let lineData = Data(pending[pending.startIndex..<newline])
            pending = Data(pending[pending.index(after: newline)...])
            events.append(contentsOf: handle(line: lineData))
        }
        return events
    }

    /// 流结束，给出一轮完整回复。空回复返回 nil（与 `parseAgentResponse` 同一条口径）。
    mutating func finish() -> AgentTurnResponse? {
        if !pending.isEmpty {
            // 最后一行没带换行：照样吃掉，正文算进最终回复。
            let rest = pending
            pending = Data()
            _ = handle(line: rest)
        }

        if !sawFrame {
            guard !raw.isEmpty else { return nil }
            return ChatClient.parseAgentResponse(kind: kind, data: raw)
        }

        let toolCalls = order.compactMap { index -> AgentToolCall? in
            guard let call = calls[index], !call.name.isEmpty else { return nil }
            return AgentToolCall(
                id: callID(call, index: index),
                name: call.name,
                argumentsJSON: argumentsJSON(call)
            )
        }
        guard !text.isEmpty || !toolCalls.isEmpty else { return nil }
        return AgentTurnResponse(content: text, toolCalls: toolCalls, finishReason: finishReason)
    }

    // MARK: - 一帧

    /// 处理一行 SSE。注释行、`event:` / `id:` 之类与正文无关的字段一律跳过。
    private mutating func handle(line data: Data) -> [ChatStreamEvent] {
        guard var line = String(data: data, encoding: .utf8) else { return [] }
        if line.hasSuffix("\r") { line.removeLast() }
        guard line.hasPrefix("data:") else { return [] }
        let payload = line.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
        // OpenAI 兼容的收尾标记。Anthropic / Gemini 用各自的事件收尾。
        if payload == "[DONE]" { return [] }
        guard let body = payload.data(using: .utf8) else { return [] }
        sawFrame = true
        raw = Data()
        return frame(body)
    }

    /// 一帧的 JSON 分派。
    private mutating func frame(_ data: Data) -> [ChatStreamEvent] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }

        switch kind {
        case .openAICompatible: return openAIFrame(json)
        case .anthropic: return anthropicFrame(json)
        case .gemini: return geminiFrame(json)
        }
    }

    /// OpenAI 兼容：`choices[0].delta` 里给正文碎片与工具调用碎片。
    ///
    /// 也认 `choices[0].message`：有的网关/本地服务商先吐一帧完整消息，再吐 `[DONE]`。
    private mutating func openAIFrame(_ json: [String: Any]) -> [ChatStreamEvent] {
        if let error = json["error"] as? [String: Any] {
            errorMessage = error["message"] as? String ?? "模型返回了错误"
            return []
        }
        guard let choices = json["choices"] as? [[String: Any]], let choice = choices.first else { return [] }
        // `finish_reason` 只可能出现在最后一帧，逐帧覆盖即可。
        if let reason = choice["finish_reason"] as? String { finishReason = reason }
        let delta = choice["delta"] as? [String: Any]
            ?? choice["message"] as? [String: Any]
            ?? [:]

        var events: [ChatStreamEvent] = []
        if let piece = delta["content"] as? String, !piece.isEmpty {
            text += piece
            events.append(.text(piece))
        }

        let entries = delta["tool_calls"] as? [[String: Any]] ?? []
        for (position, entry) in entries.enumerated() {
            // `index` 是服务商给的调用序号；个别服务商不给，就按这一帧里的位置排。
            let index = entry["index"] as? Int ?? position
            var call = calls[index] ?? PartialCall()
            if call.id.isEmpty, let id = entry["id"] as? String, !id.isEmpty { call.id = id }
            if let function = entry["function"] as? [String: Any] {
                if call.name.isEmpty, let name = function["name"] as? String, !name.isEmpty {
                    call.name = name
                    if !reportedToolCall {
                        reportedToolCall = true
                        events.append(.toolCallDetected)
                    }
                }
                // 参数是字符串碎片，可能只有一个 `{"qu`，必须原样拼回去。
                if let fragment = function["arguments"] as? String { call.arguments += fragment }
            }
            if !order.contains(index) { order.append(index) }
            calls[index] = call
        }
        return events
    }

    /// Anthropic：`content_block_start` 开一块，`content_block_delta` 往里追加。
    private mutating func anthropicFrame(_ json: [String: Any]) -> [ChatStreamEvent] {
        switch json["type"] as? String {
        case "content_block_start":
            let index = json["index"] as? Int ?? 0
            guard let block = json["content_block"] as? [String: Any] else { return [] }
            if block["type"] as? String == "tool_use" {
                var call = calls[index] ?? PartialCall()
                call.id = block["id"] as? String ?? ""
                call.name = block["name"] as? String ?? ""
                // `input` 一般是空对象，参数走 delta；真给了非空就直接当作参数原文。
                if let input = block["input"] as? [String: Any], !input.isEmpty,
                   let encoded = Self.encode(input) {
                    call.arguments = encoded
                }
                if !order.contains(index) { order.append(index) }
                calls[index] = call
                guard !call.name.isEmpty, !reportedToolCall else { return [] }
                reportedToolCall = true
                return [.toolCallDetected]
            }
            guard let piece = block["text"] as? String, !piece.isEmpty else { return [] }
            text += piece
            return [.text(piece)]

        case "content_block_delta":
            let index = json["index"] as? Int ?? 0
            guard let delta = json["delta"] as? [String: Any] else { return [] }
            if let piece = delta["text"] as? String, !piece.isEmpty {
                text += piece
                return [.text(piece)]
            }
            if let fragment = delta["partial_json"] as? String, !fragment.isEmpty {
                var call = calls[index] ?? PartialCall()
                call.arguments += fragment
                if !order.contains(index) { order.append(index) }
                calls[index] = call
            }
            return []

        case "message_delta":
            if let delta = json["delta"] as? [String: Any],
               let reason = delta["stop_reason"] as? String {
                finishReason = reason
            }
            return []

        case "error":
            if let error = json["error"] as? [String: Any] {
                errorMessage = error["message"] as? String ?? "模型返回了错误"
            }
            return []

        default:
            // `message_start` / `content_block_stop` / `message_stop` / `ping`：收尾信息都在别处。
            return []
        }
    }

    /// Gemini：正文与 `functionCall` 都是 `parts[]` 里的整块。
    private mutating func geminiFrame(_ json: [String: Any]) -> [ChatStreamEvent] {
        if let error = json["error"] as? [String: Any] {
            errorMessage = error["message"] as? String ?? "模型返回了错误"
            return []
        }
        guard let candidates = json["candidates"] as? [[String: Any]],
              let candidate = candidates.first
        else { return [] }
        if let reason = candidate["finishReason"] as? String { finishReason = reason }
        guard let content = candidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]]
        else { return [] }

        var events: [ChatStreamEvent] = []
        for (position, part) in parts.enumerated() {
            if let piece = part["text"] as? String, !piece.isEmpty {
                text += piece
                events.append(.text(piece))
                continue
            }
            guard let call = part["functionCall"] as? [String: Any],
                  let name = call["name"] as? String, !name.isEmpty
            else { continue }
            var partial = calls[position] ?? PartialCall()
            partial.name = name
            // 参数是对象；同一个 index 分几帧到也按键合并（后面的覆盖前面的）。
            if let arguments = call["args"] as? [String: Any] {
                for (key, value) in arguments { partial.objectArguments[key] = value }
            }
            if !order.contains(position) { order.append(position) }
            calls[position] = partial
            if !reportedToolCall {
                reportedToolCall = true
                events.append(.toolCallDetected)
            }
        }
        return events
    }

    // MARK: - 收尾

    /// 调用 id：OpenAI / Anthropic 用协议给的；Gemini 不给，按 parts 顺序合成，
    /// 与非流式的 `parseAgentResponse` 同一条规则，循环里才能对上结果。
    private func callID(_ call: PartialCall, index: Int) -> String {
        if !call.id.isEmpty { return call.id }
        return kind == .gemini ? "gemini-call-\(index)" : "call-\(call.name)"
    }

    /// 参数原文：字符串碎片原样给（坏 JSON 交给工具报「缺参数」，与非流式一致）；
    /// Gemini 的对象参数序列化一次。
    private func argumentsJSON(_ call: PartialCall) -> String {
        if !call.objectArguments.isEmpty {
            return Self.encode(call.objectArguments) ?? "{}"
        }
        return call.arguments.isEmpty ? "{}" : call.arguments
    }

    private static func encode(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
