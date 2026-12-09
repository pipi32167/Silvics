import XCTest
@testable import Silvics

// MARK: - Agent 开关（设置解码）

final class AgentSettingsTests: XCTestCase {

    func testAgentFieldsDefaultToEnabled() {
        let settings = AISettings()
        XCTAssertTrue(settings.agentEnabled)
        XCTAssertTrue(settings.agentAutoReview)
    }

    /// 旧版本的 plist 里没有这两个键。升级后必须默认开启，不能变成「静默关掉」。
    func testOldJSONWithoutAgentKeysDecodesEnabled() throws {
        let json = #"{"bodyLimit":4000,"historyRounds":3}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AISettings.self, from: json)
        XCTAssertTrue(decoded.agentEnabled)
        XCTAssertTrue(decoded.agentAutoReview)
    }

    func testExplicitFalseSurvivesRoundTrip() throws {
        var settings = AISettings()
        settings.agentEnabled = false
        settings.agentAutoReview = false
        let data = try JSONEncoder().encode(settings.repaired())
        let decoded = try JSONDecoder().decode(AISettings.self, from: data)
        XCTAssertFalse(decoded.agentEnabled)
        XCTAssertFalse(decoded.agentAutoReview)
    }
}

// MARK: - AppState 接入记忆与技能

/// 第 3 期：`AppState` 与 `agent/` 下的记忆、技能、变更记录之间的状态同步。
///
/// 这些用例只碰临时 vault，不联网：复盘那几条注入假的模型调用。
@MainActor
final class AgentAppIntegrationTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!

    override func setUpWithError() throws {
        vault = TempVault("agent-app")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        app = AppState(repo: repo)
    }

    override func tearDown() {
        app = nil
        repo = nil
        db = nil
        vault = nil
    }

    private var store: AgentKnowledgeStore { AgentKnowledgeStore(vaultURL: vault.url) }

    private func toolCall(_ name: String, _ arguments: [String: Any], id: String = "c1") throws -> AgentToolCall {
        let data = try JSONSerialization.data(withJSONObject: arguments)
        return AgentToolCall(id: id, name: name, argumentsJSON: String(decoding: data, as: UTF8.self))
    }

    // MARK: - 读

    func testReloadAgentKnowledgeLoadsMemorySkillsAndChanges() throws {
        try store.updateMemory("喜欢短回答", reason: "用户偏好", at: 1000)
        try store.upsertSkill(
            slug: "weekly-review", name: "周复盘", description: "每周回顾", body: "1. 翻本周笔记", at: 2000
        )

        app.reloadAgentKnowledge()

        XCTAssertEqual(app.agentMemoryText, "喜欢短回答")
        XCTAssertEqual(app.agentSkills.map(\.slug), ["weekly-review"])
        XCTAssertEqual(app.agentSkills.first?.name, "周复盘")
        XCTAssertEqual(app.agentChanges.count, 2)
        XCTAssertEqual(app.agentChanges.first?.action, .createSkill, "新的变更排在前面")
        XCTAssertEqual(app.agentChanges.last?.action, .memory)
    }

    func testReloadWithoutFilesLeavesEmptyState() {
        app.reloadAgentKnowledge()
        XCTAssertEqual(app.agentMemoryText, "")
        XCTAssertTrue(app.agentSkills.isEmpty)
        XCTAssertTrue(app.agentChanges.isEmpty)
    }

    // MARK: - 记忆

    func testSaveAgentMemoryWritesFileAndRefreshesState() throws {
        app.agentMemoryText = "代码用 Swift\n回答要短"
        app.saveAgentMemory(app.agentMemoryText)

        XCTAssertEqual(store.loadMemory().trimmingCharacters(in: .whitespacesAndNewlines), "代码用 Swift\n回答要短")
        XCTAssertEqual(app.agentMemoryText, "代码用 Swift\n回答要短")
        XCTAssertEqual(app.agentChanges.first?.action, .memory)
        XCTAssertEqual(app.statusMessage, "记忆已保存。")
    }

    func testSaveAgentMemoryOverLimitKeepsOldContent() throws {
        try store.updateMemory("旧记忆", reason: "旧")
        app.reloadAgentKnowledge()

        app.saveAgentMemory(String(repeating: "甲", count: AgentKnowledgeStore.memoryLimit + 1))

        XCTAssertEqual(store.loadMemory().trimmingCharacters(in: .whitespacesAndNewlines), "旧记忆", "超限不写盘")
        XCTAssertTrue(app.statusMessage?.contains("没保存") == true, app.statusMessage ?? "nil")
        XCTAssertEqual(app.agentMemoryText, "旧记忆", "状态仍是磁盘上那一份")
    }

    // MARK: - 技能

    func testToggleAgentSkillFlipsEnabledAndIndex() throws {
        try store.upsertSkill(slug: "note-summary", name: "摘要", description: "压成三句", body: "1. 读全文")
        app.reloadAgentKnowledge()
        XCTAssertEqual(app.agentSkills.first?.enabled, true)

        app.toggleAgentSkill(slug: "note-summary")

        XCTAssertEqual(app.agentSkills.first?.enabled, false)
        XCTAssertEqual(store.skill(slug: "note-summary")?.enabled, false, "文件里也要是 false")
        XCTAssertEqual(store.skillsSummary(), "", "禁用的技能不进技能索引")
        XCTAssertEqual(app.agentChanges.first?.action, .updateSkill)
        XCTAssertEqual(app.statusMessage, "已禁用技能 note-summary。")

        app.toggleAgentSkill(slug: "note-summary")
        XCTAssertEqual(app.agentSkills.first?.enabled, true)
        XCTAssertEqual(store.skillsSummary(), "- note-summary: 摘要 — 压成三句")
    }

    func testDeleteAgentSkillRemovesFileAndUndoRestoresIt() throws {
        try store.upsertSkill(slug: "note-summary", name: "摘要", description: "压成三句", body: "1. 读全文")
        app.reloadAgentKnowledge()

        app.deleteAgentSkill(slug: "note-summary")

        XCTAssertTrue(app.agentSkills.isEmpty)
        XCTAssertNil(store.skill(slug: "note-summary"))
        let record = try XCTUnwrap(app.agentChanges.first)
        XCTAssertEqual(record.action, .deleteSkill)
        XCTAssertEqual(app.statusMessage, "已删除技能 note-summary。")

        app.undoAgentChange(id: record.id)

        let restored = try XCTUnwrap(store.skill(slug: "note-summary"))
        XCTAssertEqual(restored.name, "摘要")
        XCTAssertEqual(restored.body, "1. 读全文")
        XCTAssertEqual(app.agentSkills.map(\.slug), ["note-summary"], "撤销后状态跟着回来")
        XCTAssertEqual(app.statusMessage, "已撤销那次变更。")
    }

    func testUndoMissingChangeReportsFailure() {
        app.undoAgentChange(id: "没有这条")
        XCTAssertTrue(app.statusMessage?.contains("撤销失败") == true, app.statusMessage ?? "nil")
    }

    // MARK: - 后台复盘

    func testRunBackgroundReviewWritesSkillAndUndoRollsItBack() async throws {
        let writeSkill = try toolCall(
            AgentToolName.upsertSkill,
            ["slug": "note-summary", "name": "摘要", "description": "压成三句",
             "body": "1. 读全文", "reason": "用户反复要摘要"]
        )
        var round = 0
        let caller: AgentLoop.LLMCaller = { _, _ in
            round += 1
            if round == 1 {
                return .success(AgentTurnResponse(toolCalls: [writeSkill]))
            }
            return .success(AgentTurnResponse(content: "已记住"))
        }

        await app.runBackgroundReview(summary: "用户每次都要求把长文压成三句话。", caller: caller)

        XCTAssertEqual(app.agentSkills.map(\.slug), ["note-summary"])
        XCTAssertNotNil(store.skill(slug: "note-summary"))

        let auto = try XCTUnwrap(app.agentLastAutoChange, "有新写入就要挂上轻提示")
        XCTAssertEqual(auto.action, .createSkill)
        XCTAssertEqual(auto.target, AgentChangeTarget.skill("note-summary"))
        XCTAssertEqual(auto.noticeTitle, "已更新技能 note-summary")

        app.undoAgentChange(id: auto.id)

        XCTAssertNil(store.skill(slug: "note-summary"), "新建的文件撤销后要删掉")
        XCTAssertTrue(app.agentSkills.isEmpty)
        XCTAssertNil(app.agentLastAutoChange, "撤销后轻提示跟着消失")
    }

    func testRunBackgroundReviewWritesMemoryAndUndoRestoresPreviousText() async throws {
        try store.updateMemory("旧记忆", reason: "旧的")
        app.reloadAgentKnowledge()

        let writeMemory = try toolCall(
            AgentToolName.updateMemory,
            ["content": "旧记忆\n代码用 Swift", "reason": "用户表露偏好"]
        )
        var round = 0
        let caller: AgentLoop.LLMCaller = { _, _ in
            round += 1
            if round == 1 {
                return .success(AgentTurnResponse(toolCalls: [writeMemory]))
            }
            return .success(AgentTurnResponse(content: "已记住"))
        }

        await app.runBackgroundReview(summary: "用户说以后代码都用 Swift。", caller: caller)

        XCTAssertEqual(app.agentMemoryText, "旧记忆\n代码用 Swift")

        let auto = try XCTUnwrap(app.agentLastAutoChange)
        XCTAssertEqual(auto.action, .memory)
        XCTAssertEqual(auto.target, AgentChangeTarget.memory)
        XCTAssertEqual(auto.noticeTitle, "已更新记忆")

        app.undoAgentChange(id: auto.id)

        XCTAssertEqual(store.loadMemory().trimmingCharacters(in: .whitespacesAndNewlines), "旧记忆")
        XCTAssertEqual(app.agentMemoryText, "旧记忆")
        XCTAssertNil(app.agentLastAutoChange)
    }

    func testRunBackgroundReviewWithoutChangesKeepsState() async throws {
        try store.updateMemory("旧记忆", reason: "旧的")
        app.reloadAgentKnowledge()
        let before = app.agentChanges.count

        await app.runBackgroundReview(summary: "今天天气不错。", caller: { _, _ in
            .success(AgentTurnResponse(content: AgentBackgroundReview.noChangeReply))
        })

        XCTAssertNil(app.agentLastAutoChange, "没写入就不该有轻提示")
        XCTAssertEqual(app.agentChanges.count, before)
        XCTAssertEqual(app.agentMemoryText, "旧记忆")
    }

    func testDismissAgentLastAutoChangeClearsHintOnly() async throws {
        let writeMemory = try toolCall(
            AgentToolName.updateMemory,
            ["content": "记住了", "reason": "偏好"]
        )
        var round = 0
        let caller: AgentLoop.LLMCaller = { _, _ in
            round += 1
            if round == 1 {
                return .success(AgentTurnResponse(toolCalls: [writeMemory]))
            }
            return .success(AgentTurnResponse(content: "已记住"))
        }

        await app.runBackgroundReview(summary: "用户偏爱短回答。", caller: caller)
        XCTAssertNotNil(app.agentLastAutoChange)

        app.dismissAgentLastAutoChange()

        XCTAssertNil(app.agentLastAutoChange)
        XCTAssertEqual(store.loadMemory().trimmingCharacters(in: .whitespacesAndNewlines), "记住了", "关提示不动文件")
        XCTAssertFalse(app.agentChanges.isEmpty, "关提示不动变更记录")
    }
}
