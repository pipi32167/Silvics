import AppKit
import XCTest
@testable import Silvics

// MARK: - 扫描与筛选（纯函数）

/// issue #102 第 5 条：输入框 `/` 命令的词法、候选与发送时解析。
final class AIComposerCommandScannerTests: XCTestCase {

    private func skill(
        _ slug: String, _ name: String, _ description: String,
        enabled: Bool = true, body: String = "做法"
    ) -> AgentSkill {
        AgentSkill(
            slug: slug, name: name, description: description, enabled: enabled,
            updatedAt: 0, usageCount: 0, body: body
        )
    }

    private var samples: [AgentSkill] {
        [
            skill("concept-note-summary", "概念笔记总结", "把一篇概念笔记压成三行摘要，保留双链"),
            skill("weekly-review", "每周复盘", "把一周日记里的未完成待办整理成下周计划"),
            skill("journal-weekly-review-dormant", "每周复盘（旧）", "停用的旧版本", enabled: false),
        ]
    }

    // MARK: 词法

    func testSlashAtBoundaryIsACommand() throws {
        let bare = try XCTUnwrap(AIComposerCommands.activeQuery(in: "/", caret: 1))
        XCTAssertEqual(bare.range, NSRange(location: 0, length: 1))
        XCTAssertEqual(bare.needle, "", "只打一个斜杠时列出全部")
        XCTAssertNil(bare.kind, "只打了 / 还没选种类")

        let typed = try XCTUnwrap(AIComposerCommands.activeQuery(in: "总结一下 /skill:con", caret: 15))
        XCTAssertEqual(typed.range, NSRange(location: 5, length: 10))
        XCTAssertEqual(typed.needle, "con")
        XCTAssertEqual(typed.kind, .skill, "列表头按已打出的种类显示")

        let afterLineBreak = try XCTUnwrap(AIComposerCommands.activeQuery(in: "第一行\n/sk", caret: 7))
        XCTAssertEqual(afterLineBreak.needle, "", "`/sk` 还是种类名的前缀，先列全部")
    }

    func testSlashInsideURLsFractionsAndWordsIsNotACommand() {
        XCTAssertNil(AIComposerCommands.activeQuery(in: "https://example.com/a/b", caret: 23))
        XCTAssertNil(AIComposerCommands.activeQuery(in: "1/2", caret: 3))
        XCTAssertNil(AIComposerCommands.activeQuery(in: "甲/乙", caret: 3))
        XCTAssertNil(AIComposerCommands.activeQuery(in: "abc/def", caret: 7))
    }

    func testCommandWordStopsAtPunctuation() {
        XCTAssertNil(AIComposerCommands.activeQuery(in: "/skill:con,", caret: 11), "逗号表示命令已经结束")
        XCTAssertNil(AIComposerCommands.activeQuery(in: "/skill:con。", caret: 11))
        XCTAssertNotNil(AIComposerCommands.activeQuery(in: "/skill:con.", caret: 11), "点号还在 slug 字符集里")
    }

    func testQueryRangeCoversTheWholeWordWhenCaretIsInTheMiddle() throws {
        let query = try XCTUnwrap(AIComposerCommands.activeQuery(in: "/skill:concept", caret: 10))
        XCTAssertEqual(query.range, NSRange(location: 0, length: 14), "整段替换，不能只换前半截")
        XCTAssertEqual(query.needle, "con")
    }

    // MARK: 候选

    func testCandidatesFilterBySlugNameDescriptionAndEnabled() {
        let bySlug = AIComposerCommands.candidates(skills: samples, needle: "concept")
        XCTAssertEqual(bySlug.map(\.id), ["skill:concept-note-summary"])

        let byName = AIComposerCommands.candidates(skills: samples, needle: "复盘")
        XCTAssertEqual(byName.map(\.id), ["skill:weekly-review"], "停用那条同名也不进候选")

        let byDescription = AIComposerCommands.candidates(skills: samples, needle: "摘要")
        XCTAssertEqual(byDescription.map(\.id), ["skill:concept-note-summary"])

        let upper = AIComposerCommands.candidates(skills: samples, needle: "WEEKLY")
        XCTAssertEqual(upper.map(\.id), ["skill:weekly-review"], "筛选不分大小写")

        let all = AIComposerCommands.candidates(skills: samples, needle: "")
        XCTAssertEqual(all.count, 2, "只列已启用")

        let canonical = AIComposerCommands.candidates(skills: samples, needle: "weekly")
        XCTAssertEqual(canonical.first?.insertion, "/skill:weekly-review")
        XCTAssertEqual(canonical.first?.kind, .skill)
        XCTAssertEqual(canonical.first?.title, "每周复盘")
    }

    func testCandidatesPutPrefixMatchesFirst() {
        let skills = [
            skill("a-weekly", "周记", ""),
            skill("weekly", "每周", ""),
        ]
        XCTAssertEqual(
            AIComposerCommands.candidates(skills: skills, needle: "week").map(\.id),
            ["skill:weekly", "skill:a-weekly"]
        )
    }

    // MARK: 发送时解析

    func testResolvedSkillsOnlyAtTokenBoundaries() {
        let skills = samples
        XCTAssertEqual(
            AIComposerCommands.resolvedSkills(in: "用 /skill:weekly-review 收尾", skills: skills).map(\.slug),
            ["weekly-review"]
        )
        XCTAssertEqual(
            AIComposerCommands.resolvedSkills(in: "第一行\n/skill:weekly-review", skills: skills).map(\.slug),
            ["weekly-review"]
        )
        XCTAssertEqual(
            AIComposerCommands.resolvedSkills(in: "/skill:weekly-review.", skills: skills).map(\.slug),
            ["weekly-review"],
            "句号留在正文里，命令照样解出来"
        )
        XCTAssertTrue(
            AIComposerCommands.resolvedSkills(in: "前缀/skill:weekly-review", skills: skills).isEmpty,
            "命令词前面必须是行首或空白"
        )
        XCTAssertTrue(
            AIComposerCommands.resolvedSkills(in: "https://example.com/skill:weekly-review", skills: skills).isEmpty
        )
        XCTAssertTrue(
            AIComposerCommands.resolvedSkills(in: "/skill:weekly-reviewx", skills: skills).isEmpty,
            "不是已知 slug 的一部分就不能硬认"
        )
        XCTAssertTrue(
            AIComposerCommands.resolvedSkills(in: "/skill:journal-weekly-review-dormant", skills: skills).isEmpty,
            "停用的技能解不出来"
        )
        XCTAssertTrue(
            AIComposerCommands.resolvedSkills(in: "/skill:not-installed", skills: skills).isEmpty,
            "删掉的技能解不出来"
        )
    }

    func testResolvedSkillsTakeLongestMatchAndDedupe() {
        let skills = [skill("foo", "Foo", ""), skill("foo.bar", "Foo Bar", "")]
        XCTAssertEqual(
            AIComposerCommands.resolvedSkills(in: "/skill:foo.bar 先说长的那条", skills: skills).map(\.slug),
            ["foo.bar"]
        )
        XCTAssertEqual(
            AIComposerCommands.resolvedSkills(in: "/skill:foo /skill:foo", skills: skills).map(\.slug),
            ["foo"],
            "同一篇只带一次全文"
        )
        XCTAssertEqual(
            AIComposerCommands.resolvedSkills(in: "/skill:foo.bar /skill:foo", skills: skills).map(\.slug),
            ["foo.bar", "foo"]
        )
    }

    func testContextCarriesNamedSkillInstructionsAndCapsTheBody() throws {
        let longBody = String(repeating: "技能正文。", count: 2000)
        var request = AIContextRequest(question: "总结一下")
        request.agentCommandSkills = [skill("concept-note-summary", "概念笔记总结", "", body: longBody)]
        let messages = AIContextBuilder.build(request)
        let system = try XCTUnwrap(messages.first?.content)
        XCTAssertTrue(system.contains("技能《概念笔记总结》（concept-note-summary）"))
        XCTAssertTrue(system.contains("按这些说明执行"), "应用已经读出来了，不是让模型自己去 read_skill")
        XCTAssertTrue(system.contains(AIContextBuilder.omittedMarker), "超长正文按证据上限截断")
        XCTAssertFalse(system.contains(longBody), "整篇 10000 字不能原样塞进提示词")
    }
}

// MARK: - AppState 行为

/// 捕获实际发出去的请求正文；回一段固定回答，零网络。
private final class SkillCommandRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [Data] = []

    func append(_ data: Data) {
        lock.lock()
        bodies.append(data)
        lock.unlock()
    }

    var all: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return bodies
    }

    var count: Int { all.count }

    var transport: ChatStreamTransport {
        ChatStreamTransport { [self] built in
            append(built.body)
            let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
            continuation.yield(Data(#"data: {"choices":[{"index":0,"delta":{"content":"好"},"finish_reason":null}]}"#.utf8))
            continuation.yield(Data("data: [DONE]\n\n".utf8))
            continuation.finish()
            return (200, stream)
        }
    }
}

/// 固定失败（500）的通道：最后一条消息停在用户提问上，「重试」才出得来。
private final class SkillCommandFailures: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [Data] = []

    var all: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return bodies
    }

    var count: Int { all.count }

    var transport: ChatStreamTransport {
        ChatStreamTransport { [self] built in
            lock.lock()
            bodies.append(built.body)
            lock.unlock()
            let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
            continuation.yield(Data("upstream down".utf8))
            continuation.finish()
            return (500, stream)
        }
    }
}

@MainActor
final class Issue102SkillCommandAppTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var app: AppState!

    override func setUpWithError() throws {
        vault = TempVault("issue102-skills")
        db = try AppDatabase.makeInMemory()
        app = AppState(repo: vault.repo(db))
        // 设置一律从头来：真实 UserDefaults 里的开关会把用例的取向改掉。
        app.aiSettings = AISettings()
        app.aiSettings.agentEnabled = false
        app.aiSettings.agentAutoReview = false
        app.webSearchSettings = WebSearchSettings(enabled: false, maxResults: 3, timeoutSeconds: 2)
        app.aiProviderOverride = (
            config: ProviderConfig(
                name: "magpie", kind: .openAICompatible,
                baseURL: "http://127.0.0.1:3425/v1",
                chatModel: "auto/deepseek-v4.1-flash", requiresKey: false
            ),
            key: ""
        )

        let store = AgentKnowledgeStore(vaultURL: vault.url)
        try store.upsertSkill(
            slug: "weekly-review", name: "每周复盘",
            description: "把一周日记里的未完成待办整理成下周计划",
            body: "第一步：读最近 7 天日记。",
            at: 1000
        )
        try store.upsertSkill(
            slug: "concept-note-summary", name: "概念笔记总结",
            description: "把一篇概念笔记压成三行摘要，保留双链",
            body: "原文里的双链原样保留，不改成纯文本。",
            at: 2000
        )
        try store.upsertSkill(
            slug: "retired-skill", name: "已停用技能", description: "不该出现在候选里",
            body: "停用", enabled: false, at: 3000
        )
    }

    override func tearDown() {
        app = nil
        db = nil
        vault = nil
    }

    private func type(_ text: String) {
        app.aiInput = text
        app.refreshAICommandCandidates(caret: (text as NSString).length)
    }

    private func waitUntil(
        _ what: String,
        timeout: TimeInterval = 3,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(condition(), "等不到：\(what)", file: file, line: line)
    }

    private func systemText(of body: Data) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let messages = json["messages"] as? [[String: Any]],
              let system = messages.first?["content"] as? String
        else { return "" }
        return system
    }

    // MARK: 候选

    func testTypingSlashListsEnabledSkillsAndFiltersAsYouType() {
        type("/")
        XCTAssertNotNil(app.aiCommandQuery)
        XCTAssertEqual(app.aiCommandCandidates.map(\.id), ["skill:concept-note-summary", "skill:weekly-review"])

        type("/skill:复盘")
        XCTAssertEqual(app.aiCommandCandidates.map(\.id), ["skill:weekly-review"])

        type("/skill:已停用")
        XCTAssertNotNil(app.aiCommandQuery, "查询还在，只是没有命中")
        XCTAssertTrue(app.aiCommandCandidates.isEmpty)
    }

    func testSelectionWrapsAndStaysInRange() {
        type("/")
        XCTAssertEqual(app.aiCommandSelection, 0)
        app.moveAICommandSelection(-1)
        XCTAssertEqual(app.aiCommandSelection, 1)
        app.moveAICommandSelection(1)
        XCTAssertEqual(app.aiCommandSelection, 0)

        type("/skill:量子")
        app.moveAICommandSelection(1)
        XCTAssertEqual(app.aiCommandSelection, 0, "没有候选时上下键不动")
    }

    func testCommitInsertsCanonicalTokenAndDoesNotSend() {
        type("/skill:复盘")
        let caret = app.commitAICommand()
        XCTAssertEqual(app.aiInput, "/skill:weekly-review")
        XCTAssertEqual(caret, ("/skill:weekly-review" as NSString).length)
        XCTAssertNil(app.aiTask)
        XCTAssertTrue(app.aiVisibleMessages.isEmpty, "选候选只改草稿，不发请求")
        XCTAssertNil(app.aiCommandQuery)

        // 插入之后同一份草稿不再弹列表：光标停在命令词里也不重开。
        app.refreshAICommandCandidates(caret: caret)
        XCTAssertNil(app.aiCommandQuery)
        XCTAssertTrue(app.aiCommandCandidates.isEmpty)
    }

    func testCommitByClickedIDSelectsThatCandidate() {
        type("/")
        let caret = app.commitAICommand(id: "skill:weekly-review")
        XCTAssertEqual(app.aiInput, "/skill:weekly-review")
        XCTAssertEqual(caret, ("/skill:weekly-review" as NSString).length)
    }

    func testEscapeDismissesUntilTheDraftChanges() {
        type("/skill:复")
        XCTAssertFalse(app.aiCommandCandidates.isEmpty)
        app.dismissAICommandCandidates()
        XCTAssertNil(app.aiCommandQuery)

        app.refreshAICommandCandidates(caret: (app.aiInput as NSString).length)
        XCTAssertNil(app.aiCommandQuery, "光标没动，不再弹回来")

        type("/skill:复盘")
        XCTAssertNotNil(app.aiCommandQuery, "改了草稿就照常筛选")
        XCTAssertEqual(app.aiCommandCandidates.count, 1)
    }

    // MARK: 发送

    func testSendLoadsTheNamedSkillBodyIntoTheRequest() async throws {
        let requests = SkillCommandRequests()
        app.aiStreamTransport = requests.transport
        let draft = "/skill:concept-note-summary 把这篇压成三行"
        type(draft)

        app.sendAIQuestion()
        await waitUntil("请求发出去") { requests.count == 1 }

        let system = systemText(of: try XCTUnwrap(requests.all.first))
        XCTAssertTrue(system.contains("技能《概念笔记总结》（concept-note-summary）"))
        XCTAssertTrue(system.contains("原文里的双链原样保留"), "技能全文由应用读出来，不靠模型决定")
        XCTAssertFalse(system.contains("已停用技能"), "没点名的技能不进提示词")

        XCTAssertEqual(
            app.aiVisibleMessages.first(where: \.isUser)?.content, draft,
            "会话里存的是用户原话，命令词不删、技能正文不插进消息"
        )
        XCTAssertFalse(app.aiVisibleMessages.contains { $0.content.contains("原文里的双链原样保留") })
        XCTAssertTrue(app.aiInput.isEmpty, "发送后输入框清空，候选也一起收起")
        XCTAssertNil(app.aiCommandQuery)
    }

    func testRetryRebuildsTheSameSkillRequestWithoutAppendingAUserMessage() async throws {
        let requests = SkillCommandFailures()
        app.aiStreamTransport = requests.transport
        let draft = "/skill:weekly-review 看看这周"
        type(draft)
        app.sendAIQuestion()
        await waitUntil("第一轮失败回来") {
            requests.count == 1 && !app.aiIsSending && app.aiError != nil
        }
        XCTAssertEqual(app.aiVisibleMessages.filter(\.isUser).count, 1)

        app.retryAILastQuestion()
        await waitUntil("重试也发出去了") { requests.count == 2 }
        let retried = systemText(of: try XCTUnwrap(requests.all.last))
        XCTAssertTrue(retried.contains("第一步：读最近 7 天日记。"), "重试仍然带技能全文")
        XCTAssertEqual(app.aiVisibleMessages.filter(\.isUser).count, 1, "重试不追加新的用户消息")
        XCTAssertEqual(app.aiVisibleMessages.first(where: \.isUser)?.content, draft)
    }

    func testRemovedSkillIsIgnoredButTheDraftStillSends() async throws {
        let requests = SkillCommandRequests()
        app.aiStreamTransport = requests.transport
        let draft = "/skill:gone-skill 你好"
        type(draft)
        app.sendAIQuestion()
        await waitUntil("请求发出去") { requests.count == 1 }

        let system = systemText(of: try XCTUnwrap(requests.all.first))
        XCTAssertFalse(system.contains("/skill:"), "没有对应技能时不注入任何指令")
        XCTAssertEqual(app.aiVisibleMessages.first(where: \.isUser)?.content, draft)
        XCTAssertTrue(app.aiSettings.agentEnabled == false)
    }
}

// MARK: - 键盘

/// 输入框里的按键：有候选才拦 ↑↓ / Return，Esc 只收命令列表，组字期间一个都不拦。
final class AIComposerCommandKeyTests: XCTestCase {

    private func makeWindow() throws -> (NSWindow, NSTextView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let composer = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView = composer
        XCTAssertTrue(window.makeFirstResponder(composer))
        return (window, composer)
    }

    private func key(
        _ code: UInt16, _ modifiers: NSEvent.ModifierFlags, in window: NSWindow
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "x",
            charactersIgnoringModifiers: "x", isARepeat: false, keyCode: code
        ))
    }

    private static let up: UInt16 = 126
    private static let down: UInt16 = 125
    private static let escape: UInt16 = 53
    private static let ret: UInt16 = 36

    func testReturnOnlyCommitsWhenCandidatesAreVisible() throws {
        let (window, _) = try makeWindow()
        var commits = 0
        var sends = 0
        var moves: [Int] = []
        var dismisses = 0

        let noMatch = AIChatPanelView.handleComposerKey(
            try key(Self.ret, [], in: window), composerFocused: true,
            candidateCount: 0, isCommandActive: true,
            move: { moves.append($0) }, commit: { commits += 1 },
            dismiss: { dismisses += 1 }, send: { sends += 1 }
        )
        XCTAssertNotNil(noMatch, "没有匹配时 Return 要交给文本输入换行")

        let picked = AIChatPanelView.handleComposerKey(
            try key(Self.ret, [], in: window), composerFocused: true,
            candidateCount: 2, isCommandActive: true,
            move: { moves.append($0) }, commit: { commits += 1 },
            dismiss: { dismisses += 1 }, send: { sends += 1 }
        )
        XCTAssertNil(picked)
        XCTAssertEqual(commits, 1)
        XCTAssertEqual(sends, 0)
        XCTAssertEqual(dismisses, 0)
    }

    func testArrowsMoveOnlyWithCandidatesAndEscapeDismissesTheList() throws {
        let (window, _) = try makeWindow()
        var moves: [Int] = []
        var dismisses = 0
        func handle(_ code: UInt16, candidates: Int, active: Bool) throws -> NSEvent? {
            try AIChatPanelView.handleComposerKey(
                key(code, [], in: window), composerFocused: true,
                candidateCount: candidates, isCommandActive: active,
                move: { moves.append($0) }, dismiss: { dismisses += 1 }
            )
        }

        XCTAssertNil(try handle(Self.up, candidates: 3, active: true))
        XCTAssertNil(try handle(Self.down, candidates: 3, active: true))
        XCTAssertEqual(moves, [-1, 1])

        XCTAssertNotNil(try handle(Self.up, candidates: 0, active: true), "没候选时方向键归文本输入")
        XCTAssertNil(try handle(Self.escape, candidates: 0, active: true))
        XCTAssertEqual(dismisses, 1)
        XCTAssertNotNil(try handle(Self.escape, candidates: 0, active: false), "没有命令列表时不吞 Esc")
    }

    func testComposingTextBypassesCandidatesAndCommandReturnStillSends() throws {
        let (window, composer) = try makeWindow()
        var commits = 0
        var sends = 0

        composer.setMarkedText(
            "fu", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertTrue(composer.hasMarkedText())
        for code in [Self.ret, Self.up, Self.down, Self.escape] {
            XCTAssertNotNil(
                try AIChatPanelView.handleComposerKey(
                    key(code, [], in: window), composerFocused: true,
                    candidateCount: 2, isCommandActive: true,
                    commit: { commits += 1 }, send: { sends += 1 }
                ),
                "组字期间键位不能拦（\(code)）"
            )
        }
        XCTAssertEqual(commits, 0)
        composer.unmarkText()

        XCTAssertNil(try AIChatPanelView.handleComposerKey(
            key(Self.ret, .command, in: window), composerFocused: true,
            candidateCount: 2, isCommandActive: true,
            commit: { commits += 1 }, send: { sends += 1 }
        ))
        XCTAssertEqual(sends, 1, "候选开着时 ⌘↩ 仍然发送")
        XCTAssertEqual(commits, 0)

        XCTAssertNotNil(try AIChatPanelView.handleComposerKey(
            key(Self.ret, .shift, in: window), composerFocused: true,
            candidateCount: 2, isCommandActive: true,
            commit: { commits += 1 }
        ), "⇧↩ 还是换行")
    }
}
