import XCTest
@testable import Silvics

// MARK: - 按调用次序发流的假通道

/// 单测用的流式通道：每次模型调用取走一条由用例驱动的流，零网络。
///
/// 之所以要「用例驱动」，是因为这里验的是过程中的状态：第一段到了界面、工具调用
/// 撤掉了预告正文、请求在别处跑的时候这篇什么都不显示。这些只在流还没结束时成立。
private final class GatedStreams: @unchecked Sendable {

    private let lock = NSLock()
    private let streams: [AsyncThrowingStream<Data, Error>]
    private let continuations: [AsyncThrowingStream<Data, Error>.Continuation]
    private let statuses: [Int]
    private var served = 0

    init(count: Int, statuses: [Int] = []) {
        var streams: [AsyncThrowingStream<Data, Error>] = []
        var continuations: [AsyncThrowingStream<Data, Error>.Continuation] = []
        for _ in 0..<count {
            let pair = AsyncThrowingStream<Data, Error>.makeStream()
            streams.append(pair.stream)
            continuations.append(pair.continuation)
        }
        self.streams = streams
        self.continuations = continuations
        self.statuses = statuses
    }

    /// 第 index 次调用（0 起）。越界就用最后一条，用例不必关心次数。
    func continuation(_ index: Int) -> AsyncThrowingStream<Data, Error>.Continuation {
        continuations[min(index, continuations.count - 1)]
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return served
    }

    var transport: ChatStreamTransport {
        ChatStreamTransport { [self] _ in
            lock.lock()
            let index = min(served, streams.count - 1)
            served += 1
            lock.unlock()
            let status = statuses.indices.contains(index) ? statuses[index] : 200
            return (status, streams[index])
        }
    }
}

// MARK: - 线程安全收集器

/// `onText` / `onEvent` 在流式任务里回调，不在用例的 actor 上，所以收集要自带锁。
private final class Collector<Element>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Element] = []

    func append(_ item: Element) {
        lock.lock()
        items.append(item)
        lock.unlock()
    }

    var all: [Element] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

/// `Result<_, LLMError>` 里那句话，断言用。
private extension Result where Failure == LLMError {
    var errorMessage: String {
        if case .failure(let error) = self { return error.message }
        return ""
    }
}

/// 等到条件成立（5 ms 一轮）。值一出现就往下走，不靠长睡。
private func waitFor(_ condition: () -> Bool, timeout: TimeInterval = 3) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline {
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return condition()
}

private func sse(_ payloads: [String]) -> Data {
    Data(payloads.map { "data: \($0)\n\n" }.joined().utf8)
}

private func openAIText(_ text: String) -> Data {
    sse([#"{"choices":[{"index":0,"delta":{"content":"\#(text)"},"finish_reason":null}]}"#])
}

private let openAITerminal = sse([
    #"{"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#,
    "[DONE]",
])

// MARK: - ChatClient 的流式发送

final class Issue102StreamClientTests: XCTestCase {

    private func config() -> ProviderConfig {
        ProviderConfig(name: "magpie", kind: .openAICompatible,
                       baseURL: "http://127.0.0.1:3425/v1",
                       chatModel: "auto/deepseek-v4.1-flash", requiresKey: false)
    }

    /// 增量在流结束之前就到 `onText`：这就是「动态输出」与「等整段再显示」的区别。
    func testTextArrivesBeforeTheStreamEnds() async throws {
        let gate = GatedStreams(count: 1)
        let collected = Collector<String>()
        let done = Collector<Result<String, LLMError>>()

        let task = Task {
            let result = await ChatClient.completeStreaming(
                config: config(), key: "", messages: [ChatMessage(role: "user", content: "u")],
                transport: gate.transport,
                onText: { collected.append($0) }
            )
            done.append(result)
        }

        gate.continuation(0).yield(openAIText("第一段"))
        let firstArrived = await waitFor { collected.all == ["第一段"] }
        XCTAssertTrue(firstArrived, "第一段应该在流结束之前就交出去")
        XCTAssertTrue(done.all.isEmpty, "流还没结束，结果不该已经回来")

        gate.continuation(0).yield(openAIText("，第二段"))
        let secondArrived = await waitFor { collected.all == ["第一段", "，第二段"] }
        XCTAssertTrue(secondArrived)
        gate.continuation(0).yield(openAITerminal)
        gate.continuation(0).finish()

        await task.value
        XCTAssertEqual(try done.all.first?.get(), "第一段，第二段", "最终正文就是流出来的全文")
    }

    func testHTTPErrorKeepsTheExistingWording() async {
        let gate = GatedStreams(count: 1, statuses: [401])
        let task = Task {
            await ChatClient.completeStreaming(
                config: config(), key: "", messages: [ChatMessage(role: "user", content: "u")],
                transport: gate.transport,
                onText: { _ in }
            )
        }
        // 非 2xx 的正文要读完才拼得出原因：假通道得真的把错误正文给完（真服务商也是这么做的）。
        gate.continuation(0).yield(Data(#"{"error":{"message":"invalid api key"}}"#.utf8))
        gate.continuation(0).finish()

        let result = await task.value
        // 状态码那一句与 `send` 同一条口径。
        XCTAssertTrue(result.errorMessage.contains("密钥无效"), result.errorMessage)
        XCTAssertTrue(result.errorMessage.contains("invalid api key"), result.errorMessage)
    }

    func testEmptyAnswerIsAnError() async {
        let gate = GatedStreams(count: 1)
        let task = Task {
            await ChatClient.completeStreaming(
                config: config(), key: "", messages: [ChatMessage(role: "user", content: "u")],
                transport: gate.transport,
                onText: { _ in }
            )
        }
        gate.continuation(0).yield(sse(["[DONE]"]))
        gate.continuation(0).finish()
        let result = await task.value
        XCTAssertEqual(result.errorMessage, "模型没有返回正文")
    }

    /// 取消（停止）：流当场断，报「已取消」，半截正文不会被当成回答。
    func testCancellationFailsWithTheCancelledMessage() async {
        let gate = GatedStreams(count: 1)
        let continuation = gate.continuation(0)

        let task = Task {
            await ChatClient.completeStreaming(
                config: config(), key: "", messages: [ChatMessage(role: "user", content: "u")],
                transport: gate.transport,
                onText: { _ in }
            )
        }
        continuation.yield(openAIText("写了一半"))
        let arrived = await waitFor { true }
        XCTAssertTrue(arrived)
        task.cancel()
        continuation.finish()
        let result = await task.value
        XCTAssertEqual(result.errorMessage, AgentLoop.cancelledMessage)
        XCTAssertNotEqual(result.errorMessage, "模型没有返回正文")
    }

    /// 一次响应里两个工具调用：只报一次「要调工具」，两个调用各自收全。
    func testAgentStreamingReportsToolDetectionOnce() async {
        let gate = GatedStreams(count: 1)
        let events = Collector<ChatStreamEvent>()
        let task = Task {
            await ChatClient.completeAgentStreaming(
                config: config(), key: "", messages: [.user("u")],
                tools: [AgentToolDefinition(name: AgentToolName.searchNotes, description: "搜")],
                transport: gate.transport,
                onEvent: { events.append($0) }
            )
        }
        gate.continuation(0).yield(sse([
            #"{"choices":[{"delta":{"content":"我先查。"}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c0","function":{"name":"search_notes","arguments":"{\"query\":\"甲\"}"}},{"index":1,"id":"c1","function":{"name":"search_notes","arguments":"{\"query\":\"乙\"}"}}]}}]}"#,
            "[DONE]",
        ]))
        gate.continuation(0).finish()

        let turn = try? await task.value.get()
        XCTAssertEqual(events.all, [.text("我先查。"), .toolCallDetected])
        XCTAssertEqual(turn?.toolCalls.map(\.id), ["c0", "c1"])
        XCTAssertEqual(turn?.toolCalls[1].parsedArguments()["query"] as? String, "乙")
    }
}

// MARK: - 草稿的轮次守卫

final class Issue102StreamDraftTests: XCTestCase {

    func testTextAccumulatesAndBumpsRevision() {
        var draft = AIStreamDraft(sessionID: "n1")
        XCTAssertTrue(draft.apply(.text("甲"), round: draft.round))
        XCTAssertTrue(draft.apply(.text("乙"), round: draft.round))
        XCTAssertEqual(draft.text, "甲乙")
        XCTAssertEqual(draft.revision, 2, "每变一次都要换版本号，只读编辑器才肯重画")
    }

    /// 工具调用确定后撤掉预告正文：那一段不是回答。
    func testToolDetectionClearsTentativeText() {
        var draft = AIStreamDraft(sessionID: "n1")
        _ = draft.apply(.text("我先查一下。"), round: draft.round)
        _ = draft.apply(.toolCallDetected, round: draft.round)
        XCTAssertEqual(draft.text, "")
        XCTAssertEqual(draft.revision, 2)
    }

    /// 停止后再发、或上一轮迟到的增量：轮次对不上就丢，改不到新一轮的文字。
    func testStaleRoundCannotChangeTheDraft() {
        var draft = AIStreamDraft(sessionID: "n1")
        XCTAssertFalse(draft.apply(.text("上一轮迟到的字"), round: UUID()))
        XCTAssertFalse(draft.apply(.toolCallDetected, round: UUID()))
        XCTAssertEqual(draft.text, "")
        XCTAssertEqual(draft.revision, 0)
    }

    /// 空片段（心跳帧、`content: ""`）不算一次变化，界面不会空刷。
    func testEmptyPieceIsIgnored() {
        var draft = AIStreamDraft(sessionID: "n1")
        XCTAssertFalse(draft.apply(.text(""), round: draft.round))
        XCTAssertEqual(draft.revision, 0)
    }
}

// MARK: - AppState 接入：草稿、切笔记、停止、失败

/// issue #102 第 3 项在 `AppState` 上的行为。
///
/// 全部走临时 vault 与内存库；模型通道是 `GatedStreams`，零网络。
@MainActor
final class Issue102StreamAppTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var app: AppState!

    override func setUpWithError() throws {
        vault = TempVault("issue102-stream")
        db = try AppDatabase.makeInMemory()
        app = AppState(repo: vault.repo(db))
        // 设置一律从头来：真实 UserDefaults 里的开关会把用例的取向改掉。
        app.aiSettings = AISettings()
        app.webSearchSettings = WebSearchSettings(enabled: false, maxResults: 3, timeoutSeconds: 2)
        app.aiProviderOverride = (
            config: ProviderConfig(
                name: "magpie", kind: .openAICompatible,
                baseURL: "http://127.0.0.1:3425/v1",
                chatModel: "auto/deepseek-v4.1-flash", requiresKey: false
            ),
            key: ""
        )
    }

    override func tearDown() {
        app = nil
        db = nil
        vault = nil
    }

    /// 等到条件成立。5 ms 一轮，值一出现就往下走，不靠长睡。
    private func waitUntil(
        _ what: String,
        timeout: TimeInterval = 3,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        let ok = await waitFor(condition, timeout: timeout)
        XCTAssertTrue(ok, "等不到：\(what)", file: file, line: line)
    }

    private func makeNote(_ title: String) -> String {
        guard let note = app.createNote(title: title) else {
            XCTFail("建不出笔记 \(title)")
            return ""
        }
        app.selectModule(.notes)
        app.applyScope(.note(.all))
        app.select(note.id)
        return note.id
    }

    private func assistantMessages(_ noteID: String) -> [AIMessage] {
        AIConversation.visible(app.aiStore.load(noteID: noteID).messages).filter(\.isAssistant)
    }

    private func lastUserID() -> String? {
        app.aiVisibleMessages.last(where: \.isUser)?.id
    }

    // MARK: 早期到达

    /// 第一段在本轮结束之前就进气泡；收尾只落一次盘，草稿被真正那条消息替换。
    func testDraftGrowsBeforeTheStreamEndsAndIsSavedOnce() async throws {
        app.aiSettings.agentEnabled = false
        let noteID = makeNote("间隔重复")
        let gate = GatedStreams(count: 1)
        app.aiStreamTransport = gate.transport

        app.aiInput = "该怎么排间隔？"
        app.sendAIQuestion()
        XCTAssertTrue(app.aiIsSendingHere, "发送后当前这篇就是「正在生成」")

        gate.continuation(0).yield(openAIText("第一段"))
        await waitUntil("第一段进草稿") { app.aiStreamDraft?.text == "第一段" }
        XCTAssertTrue(assistantMessages(noteID).isEmpty, "还没收尾，会话里不能有回答")

        gate.continuation(0).yield(openAIText("，第二段"))
        await waitUntil("第二段进草稿") { app.aiStreamDraft?.text == "第一段，第二段" }

        gate.continuation(0).yield(openAITerminal)
        gate.continuation(0).finish()
        await waitUntil("收尾") { !app.aiIsSending }

        XCTAssertNil(app.aiStreamDraft, "收尾后草稿要让位给落库的消息")
        let answers = assistantMessages(noteID)
        XCTAssertEqual(answers.count, 1, "成功只保存一次")
        XCTAssertEqual(answers.first?.content, "第一段，第二段")
        XCTAssertEqual(app.aiVisibleMessages.last?.isAssistant, true)
    }

    // MARK: 工具调用

    /// 工具识别出来之前先流了一段预告：那一段撤掉，工具卡片在上、最终回答在下。
    func testToolDetectionClearsTentativeTextThenFinalAnswerStreams() async throws {
        let noteID = makeNote("间隔重复")
        let gate = GatedStreams(count: 2)
        app.aiStreamTransport = gate.transport

        app.aiInput = "这几篇能合成一条结论吗？"
        app.sendAIQuestion()

        gate.continuation(0).yield(openAIText("我先查一下笔记。"))
        await waitUntil("预告正文") { app.aiStreamDraft?.text == "我先查一下笔记。" }

        gate.continuation(0).yield(sse([
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"search_notes","arguments":"{\"query\":\"间隔\"}"}}]}}]}"#
        ]))
        await waitUntil("预告正文被撤掉") { app.aiStreamDraft?.text == "" }

        gate.continuation(0).yield(openAITerminal)
        gate.continuation(0).finish()
        await waitUntil("工具跑完并开始第二轮") { app.aiToolStepsRound.steps.count == 1 }

        gate.continuation(1).yield(openAIText("能，三篇说的是一件事。"))
        await waitUntil("最终回答在流") { app.aiStreamDraft?.text == "能，三篇说的是一件事。" }
        gate.continuation(1).yield(openAITerminal)
        gate.continuation(1).finish()
        await waitUntil("收尾") { !app.aiIsSending }

        let answers = assistantMessages(noteID)
        XCTAssertEqual(answers.count, 1, "只把最终回答存一次")
        XCTAssertEqual(answers.first?.content, "能，三篇说的是一件事。")

        // 工具卡片挂在提问后面、回答前面（第 2 项），不重复挂在回答后面。
        let questionID = try XCTUnwrap(lastUserID())
        let answerID = try XCTUnwrap(app.aiVisibleMessages.last?.id)
        XCTAssertEqual(app.aiToolStepsRound.steps(after: questionID).map(\.name), [AgentToolName.searchNotes])
        XCTAssertTrue(app.aiToolStepsRound.steps(after: answerID).isEmpty)
        XCTAssertNil(app.aiStreamDraft)
    }

    // MARK: 切笔记

    /// 切到别的笔记：请求继续跑，另一篇的右栏什么都不露；回来还能看到落库的回答。
    func testSwitchingAwayKeepsTheRequestAliveAndShowsNothingElsewhere() async throws {
        app.aiSettings.agentEnabled = false
        let noteA = makeNote("间隔重复")
        let gate = GatedStreams(count: 1)
        app.aiStreamTransport = gate.transport

        app.aiInput = "该怎么排间隔？"
        app.sendAIQuestion()
        gate.continuation(0).yield(openAIText("第一段"))
        await waitUntil("第一段进草稿") { app.aiStreamDraft?.text == "第一段" }

        let noteB = makeNote("跑步记录")
        XCTAssertNotEqual(noteA, noteB)

        // 别的笔记：没有草稿、没有「正在生成」、没有失败，会话是这一篇自己的。
        XCTAssertTrue(app.aiIsSending, "切笔记不取消请求")
        XCTAssertFalse(app.aiIsSendingHere, "这一篇没有在生成")
        XCTAssertNil(app.aiStreamDraft)
        XCTAssertNil(app.aiError)
        XCTAssertTrue(app.aiVisibleMessages.isEmpty, "另一篇不能显示这一篇的会话")
        XCTAssertEqual(app.aiStream?.sessionID, noteA)

        // 切走之后继续流：仍然只动发起它的那一份。
        gate.continuation(0).yield(openAIText("，第二段"))
        await waitUntil("草稿继续长") { app.aiStream?.text == "第一段，第二段" }
        XCTAssertNil(app.aiStreamDraft, "别的笔记始终看不到这份草稿")
        XCTAssertTrue(app.aiVisibleMessages.isEmpty)

        gate.continuation(0).yield(openAITerminal)
        gate.continuation(0).finish()
        await waitUntil("在别处收尾") { !app.aiIsSending }

        XCTAssertEqual(assistantMessages(noteA).count, 1, "回答写进发起它的会话，而且只写一次")
        XCTAssertEqual(assistantMessages(noteA).first?.content, "第一段，第二段")
        XCTAssertTrue(assistantMessages(noteB).isEmpty, "另一篇一个字节都不加")
        XCTAssertNil(app.aiStream, "收尾后草稿清掉")
        XCTAssertTrue(app.aiVisibleMessages.isEmpty, "收尾也不该把另一篇的回答顶上来")

        // 回来：看到的是落库后的完整回答。
        app.select(noteA)
        XCTAssertEqual(app.aiVisibleMessages.last?.isAssistant, true)
        XCTAssertEqual(app.aiVisibleMessages.last?.content, "第一段，第二段")
    }

    /// 切到「没有选中笔记」的全局提问：请求照样不取消，全局那一份不显示这篇的草稿与回答。
    func testSwitchingToGlobalKeepsTheRequestAlive() async throws {
        app.aiSettings.agentEnabled = false
        let noteA = makeNote("间隔重复")
        let gate = GatedStreams(count: 1)
        app.aiStreamTransport = gate.transport

        app.aiInput = "该怎么排间隔？"
        app.sendAIQuestion()
        gate.continuation(0).yield(openAIText("第一段"))
        await waitUntil("第一段进草稿") { app.aiStreamDraft?.text == "第一段" }

        // 生产上的入口就是在这些分支里把 `current` 置空的（`loadAll` / 剪藏列表清空）。
        app.current = nil
        XCTAssertEqual(app.aiSessionID, AIConversation.globalID)
        XCTAssertTrue(app.aiIsSending, "切到全局也不取消请求")
        XCTAssertNil(app.aiStreamDraft)
        XCTAssertNil(app.aiError)
        XCTAssertTrue(app.aiVisibleMessages.isEmpty, "全局会话是另一份")

        gate.continuation(0).yield(openAIText("，第二段"))
        gate.continuation(0).yield(openAITerminal)
        gate.continuation(0).finish()
        await waitUntil("收尾") { !app.aiIsSending }

        XCTAssertEqual(assistantMessages(noteA).map(\.content), ["第一段，第二段"], "回答只写进发起它的那一份")
        XCTAssertTrue(AIConversation.visible(app.aiStore.load(noteID: AIConversation.globalID).messages).isEmpty,
                      "全局会话里不许出现这篇的回答")
    }

    // MARK: 停止与重试

    /// 停止：半截回答丢弃、提问保留、不落盘；再重试能正常收尾。
    func testStopDiscardsTheDraftAndKeepsTheQuestionForRetry() async throws {
        app.aiSettings.agentEnabled = false
        let noteID = makeNote("间隔重复")
        let gate = GatedStreams(count: 2)
        app.aiStreamTransport = gate.transport

        app.aiInput = "该怎么排间隔？"
        app.sendAIQuestion()
        gate.continuation(0).yield(openAIText("写了一半"))
        await waitUntil("写了一半") { app.aiStreamDraft?.text == "写了一半" }

        app.cancelAIRequest()
        XCTAssertNil(app.aiStream, "停止后草稿整体扔掉")
        XCTAssertNil(app.aiStreamDraft)
        XCTAssertFalse(app.aiIsSending)
        XCTAssertNil(app.aiError, "停止不是失败，不留失败条")
        XCTAssertEqual(app.aiVisibleMessages.map(\.role), [AIMessage.roleUser], "提问还在")
        await waitUntil("取消后的收尾不写盘") { assistantMessages(noteID).isEmpty }

        // 重试：不追加新提问，成功后只存一条回答。
        app.retryAILastQuestion()
        XCTAssertTrue(app.aiIsSendingHere)
        gate.continuation(1).yield(openAIText("能，按 1 / 3 / 7 天排。"))
        gate.continuation(1).yield(openAITerminal)
        gate.continuation(1).finish()
        await waitUntil("重试收尾") { !app.aiIsSending }

        XCTAssertEqual(assistantMessages(noteID).count, 1)
        XCTAssertEqual(assistantMessages(noteID).first?.content, "能，按 1 / 3 / 7 天排。")
        XCTAssertEqual(app.aiVisibleMessages.filter(\.isUser).count, 1, "重试不再追加提问")
    }

    /// 上一轮迟到的增量不能改到新一轮：新一轮开始后旧轮次的事件一律丢掉。
    func testLateEventFromAnOldRoundIsDropped() async throws {
        app.aiSettings.agentEnabled = false
        let noteID = makeNote("间隔重复")
        let gate = GatedStreams(count: 2)
        app.aiStreamTransport = gate.transport

        app.aiInput = "第一问"
        app.sendAIQuestion()
        let firstRound = try XCTUnwrap(app.aiStream?.round)
        gate.continuation(0).yield(openAIText("第一轮"))
        await waitUntil("第一轮在流") { app.aiStreamDraft?.text == "第一轮" }
        app.cancelAIRequest()

        app.aiInput = "第二问"
        app.sendAIQuestion()
        let secondRound = try XCTUnwrap(app.aiStream?.round)
        XCTAssertNotEqual(firstRound, secondRound)

        // 旧轮次的事件（停止前排到主线程的那一批）对不上，一个字都改不了。
        app.aiStream?.apply(.text("迟到"), round: firstRound)
        XCTAssertEqual(app.aiStreamDraft?.text, "")

        gate.continuation(1).yield(openAIText("第二轮的回答"))
        gate.continuation(1).yield(openAITerminal)
        gate.continuation(1).finish()
        await waitUntil("第二轮收尾") { !app.aiIsSending }

        XCTAssertEqual(assistantMessages(noteID).map(\.content), ["第二轮的回答"])
    }

    // MARK: 失败

    /// 失败：回答丢弃、提问保留、失败条只挂在它的会话上；切走再回来还看得到。
    func testFailureIsScopedToItsOwnSessionAndKeepsRetry() async throws {
        app.aiSettings.agentEnabled = false
        let noteA = makeNote("间隔重复")
        let gate = GatedStreams(count: 1, statuses: [500])
        app.aiStreamTransport = gate.transport

        app.aiInput = "该怎么排间隔？"
        app.sendAIQuestion()
        gate.continuation(0).yield(Data(#"{"error":{"message":"上游炸了"}}"#.utf8))
        gate.continuation(0).finish()
        await waitUntil("失败收尾") { !app.aiIsSending }

        XCTAssertEqual(app.aiStream, nil)
        XCTAssertTrue(app.aiError?.contains("服务端错误") == true, app.aiError ?? "nil")
        XCTAssertEqual(app.aiVisibleMessages.map(\.role), [AIMessage.roleUser], "提问保留，可以重试")
        XCTAssertTrue(assistantMessages(noteA).isEmpty)

        let noteB = makeNote("跑步记录")
        XCTAssertNil(app.aiError, "别的笔记不显示这一篇的失败")

        app.select(noteA)
        XCTAssertTrue(app.aiError?.contains("服务端错误") == true, "切回来还看得到那条失败")
        XCTAssertEqual(app.aiVisibleMessages.last?.isUser, true, "「重试」的前提：最后一条是提问")
        XCTAssertNotEqual(noteA, noteB)
    }

    /// 空回答按失败处理：不落一条空消息，提问留在原地。
    ///
    /// 文案就是非流式那条 `ChatClient` 失败文案（「模型没有返回正文」）：
    /// 空流在客户端那一层就判失败，不会写进会话。
    func testEmptyAnswerIsReportedAsFailure() async throws {
        app.aiSettings.agentEnabled = false
        let noteID = makeNote("间隔重复")
        let gate = GatedStreams(count: 1)
        app.aiStreamTransport = gate.transport

        app.aiInput = "该怎么排间隔？"
        app.sendAIQuestion()
        gate.continuation(0).yield(sse(["[DONE]"]))
        gate.continuation(0).finish()
        await waitUntil("收尾") { !app.aiIsSending }

        XCTAssertEqual(app.aiError, "模型没有返回正文")
        XCTAssertEqual(app.aiVisibleMessages.map(\.role), [AIMessage.roleUser])
        XCTAssertTrue(assistantMessages(noteID).isEmpty)
    }
}
