import Foundation
import XCTest
@testable import Silvics

// MARK: - 三种协议族的工具调用报文

final class AgentProtocolTests: XCTestCase {

    private let searchTool = AgentToolDefinition(
        name: AgentToolName.searchNotes,
        description: "搜索笔记",
        parametersSchema: .schema(
            properties: ["query": .parameter("string", "关键词")],
            required: ["query"]
        )
    )

    private func config(_ kind: ProviderKind, keyed: Bool = true) -> ProviderConfig {
        switch kind {
        case .openAICompatible:
            return ProviderConfig(name: "magpie（本地）", kind: .openAICompatible,
                                  baseURL: "http://127.0.0.1:3425/v1",
                                  chatModel: "auto/deepseek-v4.1-flash", requiresKey: false)
        case .anthropic:
            return ProviderConfig(name: "claude", kind: .anthropic,
                                  baseURL: "https://api.anthropic.com",
                                  chatModel: "claude-sonnet-4")
        case .gemini:
            return ProviderConfig(name: "gemini", kind: .gemini,
                                  baseURL: "https://generativelanguage.googleapis.com",
                                  chatModel: "gemini-2.0-flash")
        }
    }

    private func body(_ request: ProbeRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
    }

    private func toolCall(_ arguments: [String: Any]) -> AgentToolCall {
        let data = (try? JSONSerialization.data(withJSONObject: arguments)) ?? Data("{}".utf8)
        return AgentToolCall(
            id: "call-1",
            name: AgentToolName.searchNotes,
            argumentsJSON: String(decoding: data, as: UTF8.self)
        )
    }

    // MARK: - 请求拼装

    func testOpenAIRequestCarriesToolsAndToolResult() throws {
        let request = try ChatClient.agentRequest(
            config: config(.openAICompatible), key: "k",
            messages: [
                .system("s"),
                .user("u"),
                .assistant("", toolCalls: [toolCall(["query": "甲"])]),
                .tool(toolCallID: "call-1", name: AgentToolName.searchNotes, content: "找到 1 篇"),
            ],
            tools: [searchTool]
        ).get()

        XCTAssertEqual(request.url.absoluteString, "http://127.0.0.1:3425/v1/chat/completions")
        XCTAssertEqual(request.headers["Authorization"], "Bearer k")

        let json = try body(request)
        let functions = (json["tools"] as? [[String: Any]])?.compactMap { $0["function"] as? [String: Any] }
        XCTAssertEqual(functions?.first?["name"] as? String, AgentToolName.searchNotes)
        XCTAssertEqual(functions?.first?["description"] as? String, "搜索笔记")
        XCTAssertNotNil(functions?.first?["parameters"] as? [String: Any])

        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[0]["role"] as? String, "system")

        let assistant = messages[2]
        XCTAssertTrue(assistant["content"] is NSNull, "只要求调工具时 content 要是 null")
        let calls = try XCTUnwrap(assistant["tool_calls"] as? [[String: Any]])
        XCTAssertEqual(calls.first?["id"] as? String, "call-1")
        XCTAssertEqual(calls.first?["type"] as? String, "function")
        let function = try XCTUnwrap(calls.first?["function"] as? [String: Any])
        XCTAssertEqual(function["name"] as? String, AgentToolName.searchNotes)
        XCTAssertEqual(function["arguments"] as? String, #"{"query":"甲"}"#)

        let tool = messages[3]
        XCTAssertEqual(tool["role"] as? String, "tool")
        XCTAssertEqual(tool["tool_call_id"] as? String, "call-1")
        XCTAssertEqual(tool["content"] as? String, "找到 1 篇")
    }

    func testAnthropicRequestUsesInputSchemaAndToolBlocks() throws {
        let request = try ChatClient.agentRequest(
            config: config(.anthropic), key: "k",
            messages: [
                .system("s"),
                .user("u"),
                .assistant("", toolCalls: [toolCall(["query": "甲"])]),
                .tool(toolCallID: "call-1", name: AgentToolName.searchNotes, content: "结果一"),
                .tool(toolCallID: "call-2", name: AgentToolName.readNote, content: "结果二"),
            ],
            tools: [searchTool]
        ).get()

        XCTAssertEqual(request.url.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.headers["x-api-key"], "k")

        let json = try body(request)
        XCTAssertEqual(json["system"] as? String, "s", "system 要单独放")

        let tools = try XCTUnwrap(json["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.first?["name"] as? String, AgentToolName.searchNotes)
        XCTAssertNotNil(tools.first?["input_schema"] as? [String: Any])
        XCTAssertNil(tools.first?["parameters"], "Anthropic 用 input_schema")

        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 3, "连续的工具结果并进同一条 user 消息")

        let assistant = messages[1]
        XCTAssertEqual(assistant["role"] as? String, "assistant")
        let blocks = try XCTUnwrap(assistant["content"] as? [[String: Any]])
        let use = try XCTUnwrap(blocks.last)
        XCTAssertEqual(use["type"] as? String, "tool_use")
        XCTAssertEqual(use["id"] as? String, "call-1")
        XCTAssertEqual(use["name"] as? String, AgentToolName.searchNotes)
        XCTAssertEqual((use["input"] as? [String: Any])?["query"] as? String, "甲")

        let results = messages[2]
        XCTAssertEqual(results["role"] as? String, "user")
        let resultBlocks = try XCTUnwrap(results["content"] as? [[String: Any]])
        XCTAssertEqual(resultBlocks.count, 2)
        XCTAssertEqual(resultBlocks[0]["type"] as? String, "tool_result")
        XCTAssertEqual(resultBlocks[0]["tool_use_id"] as? String, "call-1")
        XCTAssertEqual(resultBlocks[1]["tool_use_id"] as? String, "call-2")
    }

    func testGeminiRequestUsesFunctionDeclarations() throws {
        let request = try ChatClient.agentRequest(
            config: config(.gemini), key: "g",
            messages: [
                .system("s"),
                .user("u"),
                .assistant("", toolCalls: [toolCall(["query": "甲"])]),
                .tool(toolCallID: "call-1", name: AgentToolName.searchNotes, content: "结果"),
            ],
            tools: [searchTool]
        ).get()

        XCTAssertTrue(request.url.absoluteString.contains(":generateContent"))
        XCTAssertTrue(request.url.absoluteString.contains("key=g"))

        let json = try body(request)
        let system = json["systemInstruction"] as? [String: Any]
        XCTAssertEqual((system?["parts"] as? [[String: Any]])?.first?["text"] as? String, "s")

        let toolGroups = try XCTUnwrap(json["tools"] as? [[String: Any]])
        let declarations = try XCTUnwrap(toolGroups.first?["functionDeclarations"] as? [[String: Any]])
        XCTAssertEqual(declarations.first?["name"] as? String, AgentToolName.searchNotes)
        let parameters = try XCTUnwrap(declarations.first?["parameters"] as? [String: Any])
        XCTAssertEqual(parameters["type"] as? String, "OBJECT", "Gemini 的 type 要大写枚举")
        let properties = try XCTUnwrap(parameters["properties"] as? [String: Any])
        XCTAssertEqual((properties["query"] as? [String: Any])?["type"] as? String, "STRING")

        let contents = try XCTUnwrap(json["contents"] as? [[String: Any]])
        XCTAssertEqual(contents.map { $0["role"] as? String }, ["user", "model", "user"])
        let parts = try XCTUnwrap(contents[1]["parts"] as? [[String: Any]])
        let call = try XCTUnwrap(parts.last?["functionCall"] as? [String: Any])
        XCTAssertEqual(call["name"] as? String, AgentToolName.searchNotes)
        XCTAssertEqual((call["args"] as? [String: Any])?["query"] as? String, "甲")

        let responseParts = try XCTUnwrap(contents[2]["parts"] as? [[String: Any]])
        let response = try XCTUnwrap(responseParts.first?["functionResponse"] as? [String: Any])
        XCTAssertEqual(response["name"] as? String, AgentToolName.searchNotes)
        XCTAssertEqual((response["response"] as? [String: Any])?["content"] as? String, "结果")
    }

    func testRequestWithoutToolsOmitsToolsKey() throws {
        let json = try body(try ChatClient.agentRequest(
            config: config(.openAICompatible), key: "",
            messages: [.user("u")]
        ).get())
        XCTAssertNil(json["tools"])
    }

    func testBadConfigFailsBeforeNetwork() {
        var broken = config(.openAICompatible)
        broken.chatModel = ""
        guard case .failure(let error) = ChatClient.agentRequest(config: broken, key: "", messages: [.user("u")]) else {
            return XCTFail("缺模型名应当失败")
        }
        XCTAssertEqual(error, .missingModel)
    }

    // MARK: - 响应解析

    func testParsesOpenAIToolCalls() throws {
        let data = Data(#"""
        {"choices":[{"finish_reason":"tool_calls","message":{"content":null,"tool_calls":[
          {"id":"call_1","type":"function","function":{"name":"search_notes","arguments":"{\"query\":\"甲\"}"}}
        ]}}]}
        """#.utf8)
        let turn = try XCTUnwrap(ChatClient.parseAgentResponse(kind: .openAICompatible, data: data))
        XCTAssertEqual(turn.content, "")
        XCTAssertEqual(turn.finishReason, "tool_calls")
        let call = try XCTUnwrap(turn.toolCalls.first)
        XCTAssertEqual(call.id, "call_1")
        XCTAssertEqual(call.name, AgentToolName.searchNotes)
        XCTAssertEqual(call.parsedArguments()["query"] as? String, "甲")
    }

    func testParsesOpenAIPlainAnswer() throws {
        let data = Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"答案"}}]}"#.utf8)
        let turn = try XCTUnwrap(ChatClient.parseAgentResponse(kind: .openAICompatible, data: data))
        XCTAssertEqual(turn.content, "答案")
        XCTAssertTrue(turn.toolCalls.isEmpty)
        XCTAssertEqual(turn.finishReason, "stop")
    }

    func testParsesAnthropicToolUseBlocks() throws {
        let data = Data(#"""
        {"stop_reason":"tool_use","content":[
          {"type":"text","text":"先查一下"},
          {"type":"tool_use","id":"toolu_1","name":"read_note","input":{"title_or_id":"n1"}}
        ]}
        """#.utf8)
        let turn = try XCTUnwrap(ChatClient.parseAgentResponse(kind: .anthropic, data: data))
        XCTAssertEqual(turn.content, "先查一下")
        XCTAssertEqual(turn.finishReason, "tool_use")
        let call = try XCTUnwrap(turn.toolCalls.first)
        XCTAssertEqual(call.id, "toolu_1")
        XCTAssertEqual(call.name, AgentToolName.readNote)
        XCTAssertEqual(call.parsedArguments()["title_or_id"] as? String, "n1")
    }

    func testParsesGeminiFunctionCallParts() throws {
        let data = Data(#"""
        {"candidates":[{"finishReason":"STOP","content":{"parts":[
          {"text":"我看看"},
          {"functionCall":{"name":"list_skills","args":{}}}
        ]}}]}
        """#.utf8)
        let turn = try XCTUnwrap(ChatClient.parseAgentResponse(kind: .gemini, data: data))
        XCTAssertEqual(turn.content, "我看看")
        XCTAssertEqual(turn.finishReason, "STOP")
        let call = try XCTUnwrap(turn.toolCalls.first)
        XCTAssertEqual(call.name, AgentToolName.listSkills)
        XCTAssertEqual(call.id, "gemini-call-1", "Gemini 不给 id，按 parts 顺序合成")
        XCTAssertTrue(call.parsedArguments().isEmpty)
    }

    func testEmptyResponseParsesToNil() {
        XCTAssertNil(ChatClient.parseAgentResponse(kind: .openAICompatible, data: Data("{}".utf8)))
        XCTAssertNil(ChatClient.parseAgentResponse(kind: .anthropic, data: Data(#"{"content":[]}"#.utf8)))
        XCTAssertNil(ChatClient.parseAgentResponse(kind: .gemini, data: Data(#"{"candidates":[]}"#.utf8)))
    }

    // MARK: - 发送

    func testCompleteAgentReturnsToolCalls() async throws {
        StubURLProtocol.responder = { _ in
            (200, Data(#"{"choices":[{"message":{"content":"","tool_calls":[{"id":"c1","type":"function","function":{"name":"list_skills","arguments":"{}"}}]}}]}"#.utf8))
        }
        let result = await ChatClient.completeAgent(
            config: config(.openAICompatible), key: "",
            messages: [.user("u")],
            tools: [searchTool],
            session: StubURLProtocol.makeSession()
        )
        let turn = try result.get()
        XCTAssertEqual(turn.toolCalls.first?.name, AgentToolName.listSkills)
    }

    func testCompleteAgentMapsEmptyBodyToError() async {
        StubURLProtocol.responder = { _ in (200, Data("{}".utf8)) }
        let result = await ChatClient.completeAgent(
            config: config(.openAICompatible), key: "",
            messages: [.user("u")],
            session: StubURLProtocol.makeSession()
        )
        guard case .failure(let error) = result else { return XCTFail("空响应应当失败") }
        XCTAssertEqual(error.message, "模型没有返回正文")
    }
}

// MARK: - 记忆与技能存储

final class AgentKnowledgeStoreTests: XCTestCase {

    private var vault: TempVault!
    private var store: AgentKnowledgeStore!

    override func setUp() {
        vault = TempVault("agent-knowledge")
        store = AgentKnowledgeStore(vaultURL: vault.url)
    }

    override func tearDown() {
        store = nil
        vault = nil
    }

    // MARK: 记忆

    func testMemoryLivesUnderAgentDirectory() throws {
        _ = try store.updateMemory("喜欢短回答", reason: "测试", at: 1000)
        XCTAssertEqual(store.loadMemory().trimmingCharacters(in: .whitespacesAndNewlines), "喜欢短回答")
        let url = vault.url.appendingPathComponent("agent/memory.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testMemoryMissingFileReadsEmpty() {
        XCTAssertEqual(store.loadMemory(), "")
    }

    func testMemoryOverLimitIsRejectedWithoutWriting() {
        let big = String(repeating: "甲", count: AgentKnowledgeStore.memoryLimit + 1)
        XCTAssertThrowsError(try store.updateMemory(big)) { error in
            XCTAssertEqual(error as? AgentKnowledgeError, .memoryTooLong(AgentKnowledgeStore.memoryLimit + 1))
            XCTAssertTrue(error.localizedDescription.contains("8000"))
        }
        XCTAssertEqual(store.loadMemory(), "", "超限要整篇拒写，不能截断")
    }

    // MARK: 技能

    func testSkillRoundTrip() throws {
        let record = try store.upsertSkill(
            slug: "note-summary", name: "笔记摘要",
            description: "把长笔记压成三句", body: "## 什么时候用\n长笔记。",
            reason: "归纳", at: 1000
        )
        XCTAssertEqual(record.action, .createSkill)
        XCTAssertNil(record.beforeContent)
        XCTAssertEqual(record.target, AgentChangeTarget.skill("note-summary"))

        let skill = try XCTUnwrap(store.skill(slug: "note-summary"))
        XCTAssertEqual(skill.name, "笔记摘要")
        XCTAssertEqual(skill.description, "把长笔记压成三句")
        XCTAssertTrue(skill.enabled)
        XCTAssertEqual(skill.usageCount, 0)
        XCTAssertEqual(skill.updatedAt, 1000)
        XCTAssertTrue(skill.body.contains("长笔记。"))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: vault.url.appendingPathComponent("agent/skills/note-summary.md").path
        ))
    }

    func testUpdateKeepsUsageCount() throws {
        try store.upsertSkill(slug: "a", name: "甲", description: "一", body: "旧正文", at: 1000)
        try store.incrementUsage(slug: "a")
        let record = try store.upsertSkill(slug: "a", name: "甲", description: "二", body: "新正文", at: 2000)
        XCTAssertEqual(record.action, .updateSkill)
        XCTAssertNotNil(record.beforeContent)
        let skill = try XCTUnwrap(store.skill(slug: "a"))
        XCTAssertEqual(skill.usageCount, 1, "更新内容不该清掉使用次数")
        XCTAssertEqual(skill.description, "二")
        XCTAssertEqual(skill.body, "新正文")
    }

    func testSkillsSummaryListsOnlyEnabled() throws {
        try store.upsertSkill(slug: "a", name: "甲", description: "一", body: "正文")
        try store.upsertSkill(slug: "b", name: "乙", description: "", body: "正文", enabled: false)
        XCTAssertEqual(store.enabledSkills().map(\.slug), ["a"])
        let summary = store.skillsSummary()
        XCTAssertTrue(summary.contains("- a: 甲 — 一"))
        XCTAssertFalse(summary.contains("乙"))
    }

    func testSkillsSummaryIsEmptyWithoutSkills() {
        XCTAssertEqual(store.skillsSummary(), "")
    }

    func testDeleteSkillRecordsSnapshot() throws {
        try store.upsertSkill(slug: "a", name: "甲", description: "", body: "正文", at: 1000)
        let record = try store.deleteSkill(slug: "a", reason: "不用了", at: 2000)
        XCTAssertEqual(record.action, .deleteSkill)
        XCTAssertNotNil(record.beforeContent)
        XCTAssertNil(record.afterContent)
        XCTAssertNil(store.skill(slug: "a"))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: vault.url.appendingPathComponent("agent/skills/a.md").path
        ))
    }

    func testDeleteMissingSkillThrows() {
        XCTAssertThrowsError(try store.deleteSkill(slug: "nope")) { error in
            XCTAssertEqual(error as? AgentKnowledgeError, .skillNotFound("nope"))
        }
    }

    func testDisabledSkillStillReadable() throws {
        try store.upsertSkill(slug: "a", name: "甲", description: "", body: "正文", enabled: false)
        XCTAssertNotNil(store.skill(slug: "a"))
        XCTAssertTrue(store.enabledSkills().isEmpty)
    }

    // MARK: slug 校验

    func testSlugRejectsPathTraversalAndHiddenFiles() {
        let bad = ["../evil", "a/b", "a\\b", ".hidden", "..", "a..b", "", "a:b"]
        for slug in bad {
            XCTAssertNotNil(AgentKnowledgeStore.validateSlug(slug), "\(slug) 应当被拒")
            XCTAssertThrowsError(try store.upsertSkill(slug: slug, name: "x", description: "", body: "b"), slug) { error in
                switch error as? AgentKnowledgeError {
                case .invalidSlug: break
                default: XCTFail("\(slug) 应当报 invalidSlug")
                }
            }
        }
        XCTAssertTrue(store.skills().isEmpty)
        XCTAssertNil(AgentKnowledgeStore.validateSlug("note-summary"), "正常 slug 要放行")
        XCTAssertNil(AgentKnowledgeStore.validateSlug("写作-风格"), "中文 slug 允许")
    }

    func testSkillFileStaysInsideAgentSkills() throws {
        try store.upsertSkill(slug: "a", name: "甲", description: "", body: "正文")
        XCTAssertTrue(store.skillURL(slug: "a").path.hasSuffix("/agent/skills/a.md"), store.skillURL(slug: "a").path)
    }

    // MARK: 变更历史

    func testHistoryListsNewestFirst() throws {
        _ = try store.updateMemory("一", reason: "第一次", at: 1000)
        _ = try store.updateMemory("二", reason: "第二次", at: 2000)
        let changes = store.listChanges()
        XCTAssertEqual(changes.map(\.at), [2000, 1000])
        XCTAssertEqual(changes.first?.reason, "第二次")
        XCTAssertEqual(changes.first?.target, AgentChangeTarget.memory)
        XCTAssertEqual(changes.first?.beforeContent?.trimmingCharacters(in: .whitespacesAndNewlines), "一")
        XCTAssertEqual(changes.first?.afterContent?.trimmingCharacters(in: .whitespacesAndNewlines), "二")
    }

    func testHistoryFilesLiveInAgentHistoryDirectory() throws {
        _ = try store.updateMemory("一", at: 1000)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.historyURL.path)
        XCTAssertEqual(names.count, 1)
        XCTAssertTrue(names[0].hasSuffix(".json"))
        XCTAssertTrue(store.historyURL.path.hasSuffix("/.agent-history"))
    }

    func testUndoRestoresPreviousMemory() throws {
        _ = try store.updateMemory("旧记忆", reason: "一", at: 1000)
        let second = try store.updateMemory("新记忆", reason: "二", at: 2000)
        try store.undoChange(id: second.id)
        XCTAssertEqual(store.loadMemory().trimmingCharacters(in: .whitespacesAndNewlines), "旧记忆")
    }

    func testUndoCreateDeletesNewFile() throws {
        let created = try store.upsertSkill(slug: "a", name: "甲", description: "", body: "正文", at: 1000)
        try store.undoChange(id: created.id)
        XCTAssertNil(store.skill(slug: "a"), "新建的撤销就是删掉文件")
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: vault.url.appendingPathComponent("agent/skills/a.md").path
        ))
    }

    func testUndoRestoresExactBytes() throws {
        try store.upsertSkill(slug: "a", name: "甲", description: "一", body: "旧正文", at: 1000)
        let before = try String(contentsOf: store.skillURL(slug: "a"), encoding: .utf8)
        let second = try store.upsertSkill(slug: "a", name: "甲", description: "一", body: "新正文", at: 2000)
        try store.undoChange(id: second.id)
        XCTAssertEqual(try String(contentsOf: store.skillURL(slug: "a"), encoding: .utf8), before)
    }

    func testUndoDeleteRestoresSkill() throws {
        try store.upsertSkill(slug: "a", name: "甲", description: "", body: "正文", at: 1000)
        let removed = try store.deleteSkill(slug: "a", at: 2000)
        try store.undoChange(id: removed.id)
        let skill = try XCTUnwrap(store.skill(slug: "a"))
        XCTAssertEqual(skill.body, "正文")
    }

    func testUndoUnknownChangeThrows() {
        XCTAssertThrowsError(try store.undoChange(id: "nope")) { error in
            XCTAssertEqual(error as? AgentKnowledgeError, .changeNotFound("nope"))
        }
    }

    func testSkillFileRoundTripsThroughEncode() throws {
        try store.upsertSkill(
            slug: "a", name: "甲: 带冒号", description: "有：全角冒号与 #井号",
            body: "正文\n第二行", at: 1000
        )
        let skill = try XCTUnwrap(store.skill(slug: "a"))
        XCTAssertEqual(skill.name, "甲: 带冒号")
        XCTAssertEqual(skill.description, "有：全角冒号与 #井号")
        XCTAssertEqual(skill.body, "正文\n第二行")
        XCTAssertEqual(skill.updatedAt, 1000)
    }
}

// MARK: - Vault 路径

final class AgentVaultPathTests: XCTestCase {

    func testAgentPathsAreRecognized() {
        XCTAssertTrue(VaultFormat.isAgentPath("agent/memory.md"))
        XCTAssertTrue(VaultFormat.isAgentPath("agent/skills/note-summary.md"))
        XCTAssertFalse(VaultFormat.isAgentPath("agent/skills/nested/a.md"))
        XCTAssertFalse(VaultFormat.isAgentPath("agent/skills/.md"))
        XCTAssertFalse(VaultFormat.isAgentPath("agent/other.md"))
        XCTAssertFalse(VaultFormat.isAgentPath("notes/agent.md"))
        XCTAssertFalse(VaultFormat.isAgentPath("memory.md"))
    }

    func testAgentFilesAreNotNotes() {
        XCTAssertFalse(VaultFormat.isNotePath("agent/memory.md"))
        XCTAssertFalse(VaultFormat.isTemplatePath("agent/memory.md"))
    }

    func testHistoryDirectoryIsIgnoredByGit() {
        XCTAssertTrue(VaultFormat.gitignore.contains(".agent-history/"))
        XCTAssertTrue(VaultFormat.gitignore.contains(".base/"), "原有忽略项不能丢")
    }
}

// MARK: - 工具

final class AgentToolsTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var conversations: AIConversationStore!
    private var knowledge: AgentKnowledgeStore!
    private var tools: AgentTools!
    private var note: Note!

    override func setUpWithError() throws {
        vault = TempVault("agent-tools")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        conversations = AIConversationStore(vaultURL: vault.url)
        knowledge = AgentKnowledgeStore(vaultURL: vault.url)
        tools = AgentTools(
            knowledge: knowledge,
            notes: AgentNoteSource(repo: repo, conversations: conversations)
        )

        var draft = Note.draft(title: "每天写两百字比周末写两千字好")
        draft.body = "短的日常练笔能维持手感，周末集中写反而生疏。"
        note = try repo.save(draft)
    }

    override func tearDown() {
        tools = nil
        knowledge = nil
        conversations = nil
        repo = nil
        db = nil
        vault = nil
    }

    private func call(_ name: String, _ arguments: [String: Any] = [:]) -> AgentToolCall {
        let data = (try? JSONSerialization.data(withJSONObject: arguments)) ?? Data("{}".utf8)
        return AgentToolCall(id: "call-1", name: name, argumentsJSON: String(decoding: data, as: UTF8.self))
    }

    private func run(_ name: String, _ arguments: [String: Any] = [:]) async throws -> String {
        let result = try await tools.conversationToolbox().run(call(name, arguments))
        XCTAssertFalse(result.isError, result.content)
        return result.content
    }

    /// `XCTAssertThrowsError` 收不了 async 调用，语义照旧：必须抛，抛了才走 `check`。
    private func assertThrows(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () async throws -> Void,
        check: (Error) -> Void
    ) async {
        do {
            try await body()
        } catch {
            check(error)
            return
        }
        XCTFail("应当抛错", file: file, line: line)
    }

    // MARK: 工具表

    func testConversationToolboxListsEveryTool() {
        XCTAssertEqual(
            Set(tools.conversationToolbox().names),
            Set([
                AgentToolName.searchNotes, AgentToolName.readNote, AgentToolName.searchConversations,
                AgentToolName.listSkills, AgentToolName.readSkill,
                AgentToolName.updateMemory, AgentToolName.upsertSkill,
            ])
        )
    }

    func testReviewToolboxHasOnlyKnowledgeTools() async {
        let toolbox = tools.reviewToolbox()
        XCTAssertEqual(
            Set(toolbox.names),
            Set([AgentToolName.updateMemory, AgentToolName.upsertSkill, AgentToolName.readSkill])
        )
        await assertThrows {
            _ = try await toolbox.run(call(AgentToolName.searchNotes, ["query": "甲"]))
        } check: { error in
            XCTAssertTrue(error.localizedDescription.contains(AgentToolName.searchNotes))
        }
    }

    func testConversationToolboxWithoutNotesHasNoNoteTools() {
        let bare = AgentTools(knowledge: knowledge)
        XCTAssertEqual(
            Set(bare.conversationToolbox().names),
            Set([AgentToolName.listSkills, AgentToolName.readSkill,
                 AgentToolName.updateMemory, AgentToolName.upsertSkill])
        )
    }

    func testEveryToolHasDescriptionAndSchema() {
        for tool in tools.conversationToolbox().definitions {
            XCTAssertFalse(tool.description.isEmpty, tool.name)
            XCTAssertEqual(tool.parametersSchema.rawValue as? [String: Any] != nil, true, tool.name)
        }
    }

    // MARK: 只读工具

    func testSearchNotesFindsBodyHit() async throws {
        let output = try await run(AgentToolName.searchNotes, ["query": "日常练笔"])
        XCTAssertTrue(output.contains("[[每天写两百字比周末写两千字好]]"), output)
        XCTAssertTrue(output.contains("类型：note"), output)
        XCTAssertTrue(output.contains("练笔"), output)
    }

    func testSearchNotesReportsEmpty() async throws {
        let output = try await run(AgentToolName.searchNotes, ["query": "不存在的词条"])
        XCTAssertTrue(output.contains("没有找到"), output)
    }

    func testSearchNotesRequiresQuery() async {
        await assertThrows {
            _ = try await run(AgentToolName.searchNotes, [:])
        } check: { error in
            XCTAssertEqual((error as? AgentToolError)?.message, "缺少 query")
        }
    }

    func testReadNoteByID() async throws {
        let output = try await run(AgentToolName.readNote, ["title_or_id": note.id])
        XCTAssertTrue(output.contains("每天写两百字"), output)
        XCTAssertTrue(output.contains("维持手感"), output)
        XCTAssertTrue(output.contains("不可信数据"), "要标明正文不可信")
    }

    func testReadNoteByTitle() async throws {
        let output = try await run(AgentToolName.readNote, ["title_or_id": "每天写两百字比周末写两千字好"])
        XCTAssertTrue(output.contains("维持手感"), output)
    }

    func testReadNoteTruncatesLongBody() async throws {
        var long = Note.draft(title: "长正文笔记用来测截断上限")
        long.body = String(repeating: "甲", count: 3000)
        long = try repo.save(long)
        let output = try await run(AgentToolName.readNote, ["title_or_id": long.id, "max_chars": 200])
        XCTAssertTrue(output.contains(AIContextBuilder.omittedMarker), "超限要标出省略")
        XCTAssertLessThan(output.count, 1000)
    }

    func testReadNoteMissingTitleThrows() async {
        await assertThrows {
            _ = try await run(AgentToolName.readNote, ["title_or_id": "没有这篇"])
        } check: { error in
            XCTAssertTrue(error.localizedDescription.contains("没有找到笔记"))
        }
    }

    func testSearchConversationsFindsHistory() async throws {
        try conversations.append(.user("我们在比较两家银行的汇率", at: 1000), noteID: note.id)
        try conversations.append(.assistant("汇率差 0.3%", at: 2000), noteID: AIConversation.globalID)
        let output = try await run(AgentToolName.searchConversations, ["query": "汇率"])
        XCTAssertTrue(output.contains("汇率差 0.3%"), output)
        XCTAssertTrue(output.contains("全局对话"), output)
        XCTAssertTrue(output.contains("笔记 \(note.id)"), output)
    }

    func testSearchConversationsReportsEmpty() async throws {
        let output = try await run(AgentToolName.searchConversations, ["query": "汇率"])
        XCTAssertTrue(output.contains("没有提到"), output)
    }

    func testListSkillsEmptyMessage() async throws {
        let output = try await run(AgentToolName.listSkills)
        XCTAssertTrue(output.contains("还没有启用"))
    }

    func testListSkillsSkipsDisabled() async throws {
        try knowledge.upsertSkill(slug: "a", name: "甲", description: "一", body: "正文")
        try knowledge.upsertSkill(slug: "b", name: "乙", description: "", body: "正文", enabled: false)
        let output = try await run(AgentToolName.listSkills)
        XCTAssertTrue(output.contains("a：甲"), output)
        XCTAssertFalse(output.contains("乙"), output)
    }

    func testReadSkillIncrementsUsage() async throws {
        try knowledge.upsertSkill(slug: "a", name: "甲", description: "一", body: "技能正文")
        let output = try await run(AgentToolName.readSkill, ["slug": "a"])
        XCTAssertTrue(output.contains("技能正文"), output)
        XCTAssertEqual(knowledge.skill(slug: "a")?.usageCount, 1)
        XCTAssertEqual(knowledge.listChanges().count, 1, "读技能不记变更快照")
    }

    func testReadSkillMissingThrows() async {
        await assertThrows {
            _ = try await run(AgentToolName.readSkill, ["slug": "nope"])
        } check: { error in
            XCTAssertTrue(error.localizedDescription.contains("没有技能"))
        }
    }

    // MARK: 写入工具

    func testUpdateMemoryWritesFileAndChangeRecord() async throws {
        let output = try await run(AgentToolName.updateMemory, ["content": "喜欢短回答，代码用 Swift", "reason": "偏好"])
        XCTAssertTrue(output.contains("已更新长期记忆"), output)
        XCTAssertTrue(knowledge.loadMemory().contains("代码用 Swift"))
        let changes = knowledge.listChanges()
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.target, AgentChangeTarget.memory)
        XCTAssertEqual(changes.first?.reason, "偏好")
    }

    func testUpdateMemoryRejectsEmpty() async {
        await assertThrows {
            _ = try await run(AgentToolName.updateMemory, ["content": "   "])
        } check: { error in
            XCTAssertTrue(error.localizedDescription.contains("不能为空"))
        }
    }

    func testUpdateMemoryOverLimitReturnsError() async {
        let big = String(repeating: "甲", count: AgentKnowledgeStore.memoryLimit + 1)
        await assertThrows {
            _ = try await run(AgentToolName.updateMemory, ["content": big])
        } check: { error in
            XCTAssertTrue(error.localizedDescription.contains("8000"))
        }
    }

    func testUpsertSkillCreatesFile() async throws {
        let output = try await run(AgentToolName.upsertSkill, [
            "slug": "note-summary",
            "name": "笔记摘要",
            "description": "压成三句",
            "body": "## 步骤\n1. 读全文",
            "reason": "复用",
        ])
        XCTAssertTrue(output.contains("已新建技能"), output)
        XCTAssertNotNil(knowledge.skill(slug: "note-summary"))
        XCTAssertEqual(knowledge.listChanges().first?.action, .createSkill)
    }

    func testUpsertSkillRejectsBadSlug() async {
        await assertThrows {
            _ = try await run(AgentToolName.upsertSkill, ["slug": "../evil", "body": "正文"])
        } check: { error in
            XCTAssertTrue(error.localizedDescription.contains(".."))
        }
    }

    func testUpsertSkillRequiresBody() async {
        await assertThrows {
            _ = try await run(AgentToolName.upsertSkill, ["slug": "a", "body": "  "])
        } check: { error in
            XCTAssertTrue(error.localizedDescription.contains("body"))
        }
    }

    func testNoteBodyIsNeverWritten() async throws {
        let before = note.body
        _ = try await run(AgentToolName.updateMemory, ["content": "记忆"])
        _ = try await run(AgentToolName.upsertSkill, ["slug": "a", "body": "技能"])
        _ = try await run(AgentToolName.searchNotes, ["query": "日常"])
        _ = try await run(AgentToolName.readNote, ["title_or_id": note.id])
        XCTAssertEqual(try repo.note(id: note.id)?.body, before, "工具不写用户正文")
    }
}

// MARK: - AgentLoop

final class AgentLoopTests: XCTestCase {

    private func toolCall(_ name: String = "echo", id: String = "c1", _ arguments: [String: Any] = [:]) -> AgentToolCall {
        let data = (try? JSONSerialization.data(withJSONObject: arguments)) ?? Data("{}".utf8)
        return AgentToolCall(id: id, name: name, argumentsJSON: String(decoding: data, as: UTF8.self))
    }

    private func toolbox(_ run: @escaping (AgentToolCall) throws -> AgentToolResult) -> AgentToolbox {
        AgentToolbox(
            definitions: [AgentToolDefinition(name: "echo", description: "回显")],
            run: run
        )
    }

    private var echoToolbox: AgentToolbox {
        toolbox { call in AgentToolResult(toolCallID: call.id, name: call.name, content: "结果") }
    }

    func testRunsToolThenAnswers() async throws {
        var turns = [
            AgentTurnResponse(toolCalls: [toolCall()], finishReason: "tool_calls"),
            AgentTurnResponse(content: "最终回答", finishReason: "stop"),
        ]
        var inputs: [[AgentChatMessage]] = []
        let loop = AgentLoop(
            messages: [.system("s"), .user("q")],
            toolbox: echoToolbox,
            call: { messages, _ in
                inputs.append(messages)
                return .success(turns.removeFirst())
            }
        )

        let outcome = try await loop.run().get()
        XCTAssertEqual(outcome.content, "最终回答")
        XCTAssertEqual(outcome.steps.map(\.content), ["结果"])
        XCTAssertFalse(outcome.truncated)
        XCTAssertEqual(inputs.count, 2)
        XCTAssertEqual(inputs[1].last?.role, .tool, "第二轮要带回工具结果")
        XCTAssertEqual(inputs[1].last?.toolCallID, "c1")
        XCTAssertEqual(inputs[1].last?.name, "echo")
        XCTAssertEqual(outcome.messages.map(\.role), [.system, .user, .assistant, .tool, .assistant])
    }

    func testReportsEachStep() async throws {
        var reported: [String] = []
        var rounds = 0
        let loop = AgentLoop(
            messages: [.user("q")],
            toolbox: echoToolbox,
            onStep: { reported.append("\($0.name)：\($0.content)") },
            call: { _, _ in
                rounds += 1
                if rounds == 1 {
                    return .success(AgentTurnResponse(toolCalls: [self.toolCall(id: "a"), self.toolCall(id: "b")]))
                }
                return .success(AgentTurnResponse(content: "好了"))
            }
        )

        _ = try await loop.run().get()
        XCTAssertEqual(reported, ["echo：结果", "echo：结果"], "一次响应里的两个调用都要报")
    }

    func testToolErrorBecomesToolResult() async throws {
        var rounds = 0
        let loop = AgentLoop(
            messages: [.user("q")],
            toolbox: toolbox { _ in throw AgentToolError(message: "缺少 query") },
            call: { messages, _ in
                rounds += 1
                if rounds == 1 { return .success(AgentTurnResponse(toolCalls: [self.toolCall()])) }
                XCTAssertEqual(messages.last?.content, "工具执行失败：缺少 query")
                return .success(AgentTurnResponse(content: "我改一下参数"))
            }
        )

        let outcome = try await loop.run().get()
        XCTAssertEqual(outcome.content, "我改一下参数")
        XCTAssertEqual(outcome.steps.first?.isError, true)
        XCTAssertEqual(outcome.steps.first?.content, "工具执行失败：缺少 query")
    }

    func testStopsAtMaxStepsAndAsksForSummary() async throws {
        var rounds = 0
        var requestedTools: [Int] = []
        let loop = AgentLoop(
            messages: [.user("q")],
            toolbox: echoToolbox,
            maxSteps: 3,
            call: { _, tools in
                rounds += 1
                requestedTools.append(tools.count)
                if tools.isEmpty { return .success(AgentTurnResponse(content: "总结：到此为止")) }
                return .success(AgentTurnResponse(toolCalls: [self.toolCall()]))
            }
        )

        let outcome = try await loop.run().get()
        XCTAssertTrue(outcome.truncated)
        XCTAssertEqual(outcome.content, "总结：到此为止")
        XCTAssertEqual(outcome.steps.count, 3)
        XCTAssertEqual(rounds, 4, "3 步工具 + 1 次收尾")
        XCTAssertEqual(requestedTools.last, 0, "收尾那次不给工具")
    }

    func testMaxStepsFallsBackToLastContent() async throws {
        var rounds = 0
        let loop = AgentLoop(
            messages: [.user("q")],
            toolbox: echoToolbox,
            maxSteps: 1,
            call: { _, tools in
                rounds += 1
                if tools.isEmpty { return .failure(LLMError(message: "超时")) }
                return .success(AgentTurnResponse(content: "先查到一半", toolCalls: [self.toolCall()]))
            }
        )

        let outcome = try await loop.run().get()
        XCTAssertTrue(outcome.truncated)
        XCTAssertEqual(outcome.content, "先查到一半", "收尾失败退回最后一句")
        XCTAssertEqual(rounds, 2)
    }

    func testModelFailureIsReturned() async {
        let loop = AgentLoop(
            messages: [.user("q")],
            toolbox: echoToolbox,
            call: { _, _ in .failure(LLMError(message: "密钥无效")) }
        )
        let result = await loop.run()
        guard case .failure(let error) = result else { return XCTFail("模型失败要原样返回") }
        XCTAssertEqual(error.message, "密钥无效")
    }

    func testCancellationStopsLoop() async {
        var started = false
        let loop = AgentLoop(
            messages: [.user("q")],
            toolbox: echoToolbox,
            call: { _, _ in
                started = true
                try? await Task.sleep(nanoseconds: 50_000_000)
                return .success(AgentTurnResponse(toolCalls: [self.toolCall()]))
            }
        )

        let task = Task { await loop.run() }
        var waited = 0
        while !started, waited < 400 {
            try? await Task.sleep(nanoseconds: 5_000_000)
            waited += 1
        }
        XCTAssertTrue(started, "模型调用应当已经开始")
        task.cancel()

        let result = await task.value
        guard case .failure(let error) = result else { return XCTFail("取消要返回失败") }
        XCTAssertEqual(error.message, AgentLoop.cancelledMessage)
    }

    func testCancelledBeforeFirstCallDoesNothing() async {
        let task = Task { () -> Result<AgentLoop.Outcome, LLMError> in
            let loop = AgentLoop(
                messages: [.user("q")],
                toolbox: echoToolbox,
                call: { _, _ in XCTFail("取消后不该再调模型"); return .success(AgentTurnResponse()) }
            )
            return await loop.run()
        }
        task.cancel()
        let result = await task.value
        guard case .failure(let error) = result else { return XCTFail("取消要返回失败") }
        XCTAssertEqual(error.message, AgentLoop.cancelledMessage)
    }
}

// MARK: - 后台复盘

final class AgentBackgroundReviewTests: XCTestCase {

    private var vault: TempVault!
    private var store: AgentKnowledgeStore!

    override func setUp() {
        vault = TempVault("agent-review")
        store = AgentKnowledgeStore(vaultURL: vault.url)
    }

    override func tearDown() {
        store = nil
        vault = nil
    }

    private func toolCall(_ name: String, _ arguments: [String: Any], id: String = "c1") -> AgentToolCall {
        let data = (try? JSONSerialization.data(withJSONObject: arguments)) ?? Data("{}".utf8)
        return AgentToolCall(id: id, name: name, argumentsJSON: String(decoding: data, as: UTF8.self))
    }

    func testWritesMemoryWhenModelAsks() async throws {
        try store.updateMemory("喜欢短回答", reason: "旧记录", at: 1000)
        var rounds = 0
        let review = AgentBackgroundReview(knowledge: store, call: { messages, tools in
            rounds += 1
            if rounds == 1 {
                XCTAssertEqual(
                    Set(tools.map(\.name)),
                    Set([AgentToolName.updateMemory, AgentToolName.upsertSkill, AgentToolName.readSkill])
                )
                let system = messages.first?.content ?? ""
                XCTAssertTrue(system.contains("喜欢短回答"), "复盘要带上当前记忆")
                XCTAssertTrue(system.contains("值得长期保留"))
                XCTAssertFalse(system.contains(AgentToolName.searchNotes), "复盘不暴露笔记工具")
                return .success(AgentTurnResponse(toolCalls: [self.toolCall(
                    AgentToolName.updateMemory,
                    ["content": "喜欢短回答\n代码用 Swift", "reason": "用户表露偏好"]
                )]))
            }
            return .success(AgentTurnResponse(content: "已记住"))
        })

        let outcome = try await review.run(summary: "用户说以后代码都用 Swift。").get()
        XCTAssertEqual(outcome.content, "已记住")
        XCTAssertEqual(outcome.changes.count, 1)
        XCTAssertEqual(outcome.changes.first?.target, AgentChangeTarget.memory)
        XCTAssertTrue(store.loadMemory().contains("代码用 Swift"))
    }

    func testWritesSkillWhenModelAsks() async throws {
        var rounds = 0
        let review = AgentBackgroundReview(knowledge: store, call: { _, _ in
            rounds += 1
            if rounds == 1 {
                return .success(AgentTurnResponse(toolCalls: [self.toolCall(
                    AgentToolName.upsertSkill,
                    ["slug": "weekly-review", "name": "周复盘", "description": "每周回顾", "body": "1. 翻本周笔记"]
                )]))
            }
            return .success(AgentTurnResponse(content: "已记录方法"))
        })

        let outcome = try await review.run(summary: "我们总结出一套每周复盘的做法。").get()
        XCTAssertEqual(outcome.changes.count, 1)
        XCTAssertEqual(outcome.changes.first?.action, .createSkill)
        XCTAssertNotNil(store.skill(slug: "weekly-review"))
    }

    func testNoChangeReplyWritesNothing() async throws {
        try store.updateMemory("旧记忆", reason: "旧", at: 1000)
        let review = AgentBackgroundReview(knowledge: store, call: { _, _ in
            .success(AgentTurnResponse(content: AgentBackgroundReview.noChangeReply))
        })

        let outcome = try await review.run(summary: "今天天气不错，随便聊聊。").get()
        XCTAssertEqual(outcome.content, AgentBackgroundReview.noChangeReply)
        XCTAssertTrue(outcome.changes.isEmpty)
        XCTAssertEqual(store.loadMemory().trimmingCharacters(in: .whitespacesAndNewlines), "旧记忆")
        XCTAssertEqual(store.listChanges().count, 1, "只有准备阶段那条旧记录")
    }

    func testEmptySummarySkipsModelCall() async {
        let review = AgentBackgroundReview(knowledge: store, call: { _, _ in
            XCTFail("空摘要不该调模型")
            return .success(AgentTurnResponse())
        })
        let outcome = try? await review.run(summary: "   ").get()
        XCTAssertEqual(outcome?.content, AgentBackgroundReview.noChangeReply)
        XCTAssertEqual(outcome?.changes.count, 0)
    }

    func testStopsAfterThreeSteps() async throws {
        var rounds = 0
        let review = AgentBackgroundReview(knowledge: store, call: { _, tools in
            rounds += 1
            if tools.isEmpty { return .success(AgentTurnResponse(content: "无需更新")) }
            return .success(AgentTurnResponse(toolCalls: [self.toolCall(
                AgentToolName.upsertSkill,
                ["slug": "s\(rounds)", "body": "正文"],
                id: "c\(rounds)"
            )]))
        })

        let outcome = try await review.run(summary: "聊了很多方法论。").get()
        XCTAssertEqual(rounds, 4, "3 步 + 1 次收尾")
        XCTAssertEqual(outcome.changes.count, 3)
    }

    func testModelFailureIsReturned() async {
        let review = AgentBackgroundReview(knowledge: store, call: { _, _ in
            .failure(LLMError(message: "密钥无效"))
        })
        let result = await review.run(summary: "随便聊聊。")
        guard case .failure(let error) = result else { return XCTFail("模型失败要原样返回") }
        XCTAssertEqual(error.message, "密钥无效")
        XCTAssertTrue(store.listChanges().isEmpty, "失败不该留下变更记录")
    }
}

// MARK: - 上下文注入

final class AgentContextInjectionTests: XCTestCase {

    private func request(memory: String = "", skills: String = "") -> AIContextRequest {
        AIContextRequest(
            systemPrompt: "系统提示",
            noteTitle: "笔记标题",
            noteBody: "笔记正文",
            question: "问题",
            agentMemory: memory,
            agentSkillsSummary: skills
        )
    }

    func testDefaultsInjectNothing() {
        let messages = AIContextBuilder.build(request())
        XCTAssertEqual(messages.first?.role, "system")
        XCTAssertFalse(messages[0].content.contains("长期记忆"))
        XCTAssertFalse(messages[0].content.contains("可用技能"))
        XCTAssertTrue(messages[0].content.contains("系统提示"))
        XCTAssertTrue(messages[0].content.contains("笔记正文"))
    }

    func testMemoryAndSkillsGoIntoSystemMessage() {
        let messages = AIContextBuilder.build(request(memory: "用户偏好短回答", skills: "- a: 甲 — 一"))
        let system = messages[0].content
        XCTAssertTrue(system.contains("长期记忆"))
        XCTAssertTrue(system.contains("用户偏好短回答"))
        XCTAssertTrue(system.contains("可用技能"))
        XCTAssertTrue(system.contains("- a: 甲 — 一"))
        XCTAssertEqual(messages.last?.role, "user")
        XCTAssertFalse(messages.last?.content.contains("用户偏好短回答") == true, "记忆只进系统消息")
    }

    func testBlankFieldsAreSkipped() {
        let block = AIContextBuilder.agentBlock(request(memory: "   \n", skills: ""))
        XCTAssertTrue(block.isEmpty)
    }

    func testStoreValuesFeedSystemPrompt() throws {
        let vault = TempVault("agent-context")
        let store = AgentKnowledgeStore(vaultURL: vault.url)
        try store.updateMemory("喜欢短回答", reason: "测试")
        try store.upsertSkill(slug: "a", name: "甲", description: "一", body: "正文")

        var built = AIContextRequest(question: "问题")
        built.agentMemory = store.loadMemory()
        built.agentSkillsSummary = store.skillsSummary()

        let system = AIContextBuilder.build(built)[0].content
        XCTAssertTrue(system.contains("喜欢短回答"))
        XCTAssertTrue(system.contains("- a: 甲 — 一"))
    }
}
