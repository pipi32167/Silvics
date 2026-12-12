import XCTest
@testable import Silvics

/// issue #102 第 3 项：动态输出（流式）。
///
/// 这一份只测解析：三种协议族的真实 SSE 帧、工具参数碎片、任意切块与收尾。
/// 都是纯函数，不发网络、不碰库。
final class Issue102StreamParserTests: XCTestCase {

    /// 把几行 `data: …` 拼成一段 SSE 正文。
    private func sse(_ payloads: [String]) -> Data {
        Data(payloads.map { "data: \($0)\n\n" }.joined().utf8)
    }

    /// 一段一段喂，把事件收起来。
    private func feed(_ kind: ProviderKind, _ chunks: [Data]) -> (events: [ChatStreamEvent], turn: AgentTurnResponse?) {
        var parser = ChatStreamParser(kind: kind)
        var events: [ChatStreamEvent] = []
        for chunk in chunks { events.append(contentsOf: parser.consume(chunk)) }
        return (events, parser.finish())
    }

    /// 把整段 SSE 按字节切开（连多字节汉字也切两半），模拟真实的分片。
    private func bytewise(_ data: Data) -> [Data] {
        data.map { Data([$0]) }
    }

    // MARK: - OpenAI 兼容

    func testOpenAIStreamsTextIncrementally() {
        let body = sse([
            #"{"choices":[{"index":0,"delta":{"content":"你"}}]}"#,
            #"{"choices":[{"index":0,"delta":{"content":"好"}}]}"#,
            #"{"choices":[{"index":0,"delta":{"content":"呀"},"finish_reason":null}]}"#,
            #"{"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#,
            "[DONE]",
        ])
        let (events, turn) = feed(.openAICompatible, [body])

        XCTAssertEqual(events, [.text("你"), .text("好"), .text("呀")])
        XCTAssertEqual(turn?.content, "你好呀")
        XCTAssertTrue(turn?.toolCalls.isEmpty == true)
        XCTAssertEqual(turn?.finishReason, "stop")
    }

    /// 工具参数是字符串碎片：`{"query":` + `"甲"` + `}`。必须按 `index` 拼回去。
    func testOpenAIReassemblesFragmentedToolArguments() {
        let body = sse([
            #"{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"search_notes","arguments":""}}]}}]}"#,
            #"{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"query\":"}}]}}]}"#,
            #"{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"间隔\"}"}}]}}]}"#,
            #"{"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}"#,
            "[DONE]",
        ])
        let (events, turn) = feed(.openAICompatible, [body])

        XCTAssertEqual(events, [.toolCallDetected], "识别出工具只要报一次")
        let call = turn?.toolCalls.first
        XCTAssertEqual(call?.id, "call_1")
        XCTAssertEqual(call?.name, AgentToolName.searchNotes)
        XCTAssertEqual(call?.argumentsJSON, #"{"query":"间隔"}"#)
        XCTAssertEqual(call?.parsedArguments()["query"] as? String, "间隔")
        XCTAssertEqual(turn?.finishReason, "tool_calls")
    }

    /// 两个调用、参数交错到达：下标不同的碎片不能拼到一起。
    func testOpenAIFragmentsGoToTheirOwnCall() {
        let body = sse([
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c0","function":{"name":"search_notes","arguments":"{\"query\":"}},{"index":1,"id":"c1","function":{"name":"read_note","arguments":"{\"title_or_id\":"}}]}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":1,"function":{"arguments":"\"甲\"}"}},{"index":0,"function":{"arguments":"\"乙\"}"}}]}}]}"#,
            "[DONE]",
        ])
        let turn = feed(.openAICompatible, [body]).turn

        XCTAssertEqual(turn?.toolCalls.map(\.name), [AgentToolName.searchNotes, AgentToolName.readNote])
        XCTAssertEqual(turn?.toolCalls[0].argumentsJSON, #"{"query":"乙"}"#)
        XCTAssertEqual(turn?.toolCalls[1].argumentsJSON, #"{"title_or_id":"甲"}"#)
    }

    /// 工具识别之前会先流出一段「我先查一下」：它要被报成正文，调用与正文同在一轮里。
    func testTextBeforeToolCallIsKeptWithTheCall() {
        let body = sse([
            #"{"choices":[{"delta":{"content":"我先查一下笔记。"}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"search_notes","arguments":"{}"}}]}}]}"#,
            "[DONE]",
        ])
        let (events, turn) = feed(.openAICompatible, [body])

        XCTAssertEqual(events, [.text("我先查一下笔记。"), .toolCallDetected])
        XCTAssertEqual(turn?.content, "我先查一下笔记。", "协议上这一句要随 assistant 消息带回去")
        XCTAssertEqual(turn?.toolCalls.count, 1)
    }

    func testOpenAIFrameErrorBecomesMessage() {
        var parser = ChatStreamParser(kind: .openAICompatible)
        _ = parser.consume(sse([#"{"error":{"message":"模型的上下文超了"}}"#]))
        XCTAssertEqual(parser.errorMessage, "模型的上下文超了")
    }

    // MARK: - Anthropic

    func testAnthropicStreamsTextAndToolInputDeltas() {
        let body = """
        event: message_start
        data: {"type":"message_start","message":{"id":"msg_1","role":"assistant","content":[]}}

        event: content_block_start
        data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"我查一下"}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":0}

        event: content_block_start
        data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_1","name":"search_notes","input":{}}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"query\\":"}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\\"间隔\\"}"}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":1}

        event: message_delta
        data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}

        event: message_stop
        data: {"type":"message_stop"}

        """
        let (events, turn) = feed(.anthropic, [Data(body.utf8)])

        XCTAssertEqual(events, [.text("我查一下"), .toolCallDetected])
        XCTAssertEqual(turn?.content, "我查一下")
        XCTAssertEqual(turn?.finishReason, "tool_use")
        let call = turn?.toolCalls.first
        XCTAssertEqual(call?.id, "toolu_1")
        XCTAssertEqual(call?.name, AgentToolName.searchNotes)
        XCTAssertEqual(call?.argumentsJSON, #"{"query":"间隔"}"#)
    }

    func testAnthropicErrorEventBecomesMessage() {
        var parser = ChatStreamParser(kind: .anthropic)
        _ = parser.consume(Data("""
        event: error
        data: {"type":"error","error":{"type":"overloaded_error","message":"服务过载"}}

        """.utf8))
        XCTAssertEqual(parser.errorMessage, "服务过载")
    }

    // MARK: - Gemini

    func testGeminiStreamsTextAndFunctionCall() {
        let body = sse([
            #"{"candidates":[{"content":{"parts":[{"text":"我查"}]}}]}"#,
            #"{"candidates":[{"content":{"parts":[{"text":"一下"}]}}]}"#,
            #"{"candidates":[{"content":{"parts":[{"text":""},{"functionCall":{"name":"search_notes","args":{"query":"间隔"}}}]},"finishReason":"STOP"}],"usageMetadata":{}}"#,
        ])
        let (events, turn) = feed(.gemini, [body])

        XCTAssertEqual(events, [.text("我查"), .text("一下"), .toolCallDetected])
        XCTAssertEqual(turn?.content, "我查一下")
        XCTAssertEqual(turn?.finishReason, "STOP")
        let call = turn?.toolCalls.first
        XCTAssertEqual(call?.name, AgentToolName.searchNotes)
        // Gemini 不给调用 id，按 parts 顺序合成（与非流式解析同一条规则）。
        XCTAssertEqual(call?.id, "gemini-call-1")
        XCTAssertEqual(call?.parsedArguments()["query"] as? String, "间隔")
    }

    func testGeminiErrorObjectBecomesMessage() {
        var parser = ChatStreamParser(kind: .gemini)
        _ = parser.consume(sse([#"{"error":{"code":429,"message":"配额用完"}}"#]))
        XCTAssertEqual(parser.errorMessage, "配额用完")
    }

    // MARK: - 任意切块

    /// 逐字节喂（每个汉字被切两半）与整段喂，事件与结果必须一模一样。
    func testBytewiseChunksGiveTheSameResultAsOneChunk() {
        let bodies: [(ProviderKind, String)] = [
            (.openAICompatible, sse([
                #"{"choices":[{"delta":{"content":"间"}}]}"#,
                #"{"choices":[{"delta":{"content":"隔"}}]}"#,
                #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"search_notes","arguments":"{\"query\":\"间隔\"}"}}]}}]}"#,
                "[DONE]",
            ]).asText),
            (.anthropic, """
            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"间隔"}}

            event: content_block_start
            data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_2","name":"read_note","input":{}}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"title_or_id\\":\\"甲\\"}"}}

            event: message_stop
            data: {"type":"message_stop"}

            """),
            (.gemini, sse([
                #"{"candidates":[{"content":{"parts":[{"text":"间隔"}]}}]}"#,
                #"{"candidates":[{"content":{"parts":[{"functionCall":{"name":"read_note","args":{"title_or_id":"甲"}}}]},"finishReason":"STOP"}]}"#,
            ]).asText),
        ]

        for (kind, text) in bodies {
            let whole = feed(kind, [Data(text.utf8)])
            let pieces = feed(kind, bytewise(Data(text.utf8)))
            XCTAssertEqual(whole.events, pieces.events, "\(kind) 的事件在逐字节喂时不一致")
            XCTAssertEqual(whole.turn, pieces.turn, "\(kind) 的结果在逐字节喂时不一致")
            XCTAssertEqual(whole.turn?.content, "间隔")
            XCTAssertEqual(whole.turn?.toolCalls.count, 1)
        }
    }

    /// 一帧被切成「前半行 + 后半行」也要拼回来（SSE 的行不保证一次到达）。
    func testFramesSplitAcrossChunksAreReassembled() {
        let text = #"data: {"choices":[{"delta":{"content":"间隔"}}]}"# + "\n\n"
        let data = Data(text.utf8)
        let cut = data.count / 2
        let (events, turn) = feed(.openAICompatible, [data.prefix(cut), data.suffix(from: cut)])
        XCTAssertEqual(events, [.text("间隔")])
        XCTAssertEqual(turn?.content, "间隔")
    }

    // MARK: - 收尾

    func testEmptyStreamHasNoTurn() {
        let (events, turn) = feed(.openAICompatible, [sse(["[DONE]"])])
        XCTAssertTrue(events.isEmpty)
        XCTAssertNil(turn, "什么都没说 = 空回复，与非流式同一条口径")

        let (_, anthropicTurn) = feed(.anthropic, [Data("""
        event: message_stop
        data: {"type":"message_stop"}

        """.utf8)])
        XCTAssertNil(anthropicTurn)
    }

    /// 最后一帧没有换行：照样要算进结果（有的网关收尾不带空行）。
    func testFinalFrameWithoutTrailingNewlineIsUsed() {
        var parser = ChatStreamParser(kind: .openAICompatible)
        _ = parser.consume(Data(#"data: {"choices":[{"delta":{"content":"最后一帧"}}]}"#.utf8))
        XCTAssertEqual(parser.finish()?.content, "最后一帧")
    }

    /// 服务商忽略 `stream: true`、直接回整段 JSON：退到非流式解析，界面不用分岔。
    func testNonSSEBodyFallsBackToWholeResponse() {
        let body = Data(#"{"choices":[{"message":{"content":"整段回答","tool_calls":[{"id":"c1","function":{"name":"list_skills","arguments":"{}"}}]}}]}"#.utf8)
        var parser = ChatStreamParser(kind: .openAICompatible)
        XCTAssertTrue(parser.consume(body).isEmpty, "没有帧就没有增量")
        let turn = parser.finish()
        XCTAssertEqual(turn?.content, "整段回答")
        XCTAssertEqual(turn?.toolCalls.first?.name, AgentToolName.listSkills)
    }

    func testBrokenJSONFrameIsSkippedWithoutKillingTheStream() {
        let (events, turn) = feed(.openAICompatible, [
            Data("data: {不是 JSON}\n\n".utf8),
            sse([#"{"choices":[{"delta":{"content":"还能继续"}}]}"#]),
        ])
        XCTAssertEqual(events, [.text("还能继续")])
        XCTAssertEqual(turn?.content, "还能继续")
    }
}

// MARK: - 报文

/// 流式请求的报文与状态：普通问答与带工具两条路都要多一个 `stream` 标记，
/// 三种协议族各自的位置不同；其余字段一个不能变（问答那一路的报文已经在用）。
final class Issue102StreamRequestTests: XCTestCase {

    private func config(_ kind: ProviderKind) -> ProviderConfig {
        switch kind {
        case .openAICompatible:
            return ProviderConfig(name: "magpie", kind: .openAICompatible,
                                  baseURL: "http://127.0.0.1:3425/v1",
                                  chatModel: "auto/deepseek-v4.1-flash", requiresKey: false)
        case .anthropic:
            return ProviderConfig(name: "claude", kind: .anthropic,
                                  baseURL: "https://api.anthropic.com", chatModel: "claude-sonnet-4")
        case .gemini:
            return ProviderConfig(name: "gemini", kind: .gemini,
                                  baseURL: "https://generativelanguage.googleapis.com",
                                  chatModel: "gemini-2.0-flash")
        }
    }

    private func body(_ request: ProbeRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
    }

    func testOpenAIStreamFlagSitsOnTheOrdinaryRequest() throws {
        let request = try ChatClient.request(
            config: config(.openAICompatible), key: "k",
            messages: [ChatMessage(role: "user", content: "u")], stream: true
        ).get()
        XCTAssertEqual(try body(request)["stream"] as? Bool, true)
        XCTAssertEqual(request.url.absoluteString, "http://127.0.0.1:3425/v1/chat/completions")

        let plain = try ChatClient.request(
            config: config(.openAICompatible), key: "k",
            messages: [ChatMessage(role: "user", content: "u")]
        ).get()
        XCTAssertNil(try body(plain)["stream"], "非流式报文不能多个键")
    }

    func testAnthropicStreamFlagOnBothPaths() throws {
        let agent = try ChatClient.agentRequest(
            config: config(.anthropic), key: "k", messages: [.user("u")],
            tools: [.init(name: "t", description: "d")], stream: true
        ).get()
        XCTAssertEqual(try body(agent)["stream"] as? Bool, true)
        XCTAssertEqual(agent.url.absoluteString, "https://api.anthropic.com/v1/messages")
    }

    func testGeminiStreamUsesSSEEndpoint() throws {
        let request = try ChatClient.agentRequest(
            config: config(.gemini), key: "k", messages: [.user("u")], stream: true
        ).get()
        XCTAssertEqual(
            request.url.absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:streamGenerateContent?alt=sse&key=k"
        )
        let plain = try ChatClient.agentRequest(
            config: config(.gemini), key: "k", messages: [.user("u")]
        ).get()
        XCTAssertTrue(plain.url.absoluteString.hasSuffix(":generateContent?key=k"))
    }
}

private extension Data {
    /// 报文断言里偶尔要拿它跟字符串拼一段 SSE。
    var asText: String { String(decoding: self, as: UTF8.self) }
}
