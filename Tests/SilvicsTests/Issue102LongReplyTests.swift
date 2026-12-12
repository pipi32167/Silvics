import AppKit
import XCTest
@testable import Silvics

/// issue #102 第 4 项：长回答收起 / 展开。
///
/// 两条线各管一半：
/// - 排版量高度：按真实行片段裁，不是按字符数；宽度、字号一变就重新判「溢不溢出」。
/// - 展开状态：按消息 id 存在内存里，一条不影响另一条，换会话就清掉对不上的。
@MainActor
final class Issue102LongReplyLayoutTests: XCTestCase {

    private func makeEditor(_ text: String) -> (NSTextView, NoteEditorView.Coordinator, NSWindow) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 800),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 1100, height: 800))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 1100, height: 800)
        textView.textContainer?.widthTracksTextView = true
        // 与 AI 气泡的紧凑排版一致：留出列表符号的 gutter。
        textView.textContainerInset = NSSize(width: ListLayout.gutter, height: 1)
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        var parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: ChatBubbleLayout.appearance(from: AppearanceSettings()),
            editable: false,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
        parent.compact = true
        parent.autoHeight = true
        parent.previewLineLimit = ChatBubbleLayout.previewLineLimit
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()
        return (textView, coordinator, window)
    }

    // MARK: - 裁到第 8 行

    func testPreviewLineLimitIsEight() {
        XCTAssertEqual(ChatBubbleLayout.previewLineLimit, 8, "用户定的默认值是 8 行")
    }

    func testTwentyLinesOverflowAndPreviewStopsAtEighthLine() {
        let text = (1...20).map { "第 \($0) 行" }.joined(separator: "\n")
        let (textView, coordinator, window) = makeEditor(text)
        defer { window.contentView = nil }
        let heights = coordinator.measuredHeights(of: textView, width: 220, previewLineLimit: 8)

        XCTAssertGreaterThan(heights.full, heights.preview, "20 行比前 8 行高")
        XCTAssertTrue(
            ChatBubbleLayout.exceedsPreview(fullHeight: heights.full, previewHeight: heights.preview),
            "超过 8 行要出「展开」"
        )
    }

    func testExactlyEightLinesDoNotOverflow() {
        let text = (1...8).map { "第 \($0) 行" }.joined(separator: "\n")
        let (textView, coordinator, window) = makeEditor(text)
        defer { window.contentView = nil }
        let heights = coordinator.measuredHeights(of: textView, width: 220, previewLineLimit: 8)
        XCTAssertEqual(heights.full, heights.preview, accuracy: 0.001)
        XCTAssertFalse(
            ChatBubbleLayout.exceedsPreview(fullHeight: heights.full, previewHeight: heights.preview),
            "正好 8 行不折，也不出「展开」"
        )
    }

    func testShortAndEmptyRepliesDoNotOverflow() {
        let (shortView, shortCoordinator, shortWindow) = makeEditor("两行以内。\n第二行。")
        defer { shortWindow.contentView = nil }
        let short = shortCoordinator.measuredHeights(of: shortView, width: 220, previewLineLimit: 8)
        XCTAssertEqual(short.full, short.preview, accuracy: 0.001)
        XCTAssertFalse(ChatBubbleLayout.exceedsPreview(fullHeight: short.full, previewHeight: short.preview))

        let (emptyView, emptyCoordinator, emptyWindow) = makeEditor("")
        defer { emptyWindow.contentView = nil }
        let empty = emptyCoordinator.measuredHeights(of: emptyView, width: 220, previewLineLimit: 8)
        XCTAssertEqual(empty.full, empty.preview, accuracy: 0.001, "空回答没有 8 行可裁")
        XCTAssertGreaterThan(empty.full, 0, "空正文仍要占上下 inset，不能塌成 0")
    }

    // MARK: - 宽度决定溢不溢出

    func testSameLongParagraphOverflowsOnlyInNarrowPanel() {
        let text = String(repeating: "间隔的收益来自每次重新检索，而不是复习次数。", count: 20)
        let (textView, coordinator, window) = makeEditor(text)
        defer { window.contentView = nil }

        let narrow = coordinator.measuredHeights(of: textView, width: 220, previewLineLimit: 8)
        let wide = coordinator.measuredHeights(of: textView, width: 1100, previewLineLimit: 8)

        XCTAssertTrue(
            ChatBubbleLayout.exceedsPreview(fullHeight: narrow.full, previewHeight: narrow.preview),
            "200 pt 面板里一段长文字会折成 8 行以上"
        )
        XCTAssertFalse(
            ChatBubbleLayout.exceedsPreview(fullHeight: wide.full, previewHeight: wide.preview),
            "同一段在宽窗口里放得下，就不该出「展开」"
        )
        XCTAssertEqual(wide.full, wide.preview, accuracy: 0.001)
    }

    func testTableAndCodeStillMeasureFullHeight() {
        let text = """
        ## 排法
        | 情况 | 下一次 |
        | --- | --- |
        | 轻松想起 | 往后跳一档 |
        | 有点费力 | 保持 |
        | 完全想不起 | 退回上一档 |

        ```swift
        func nextInterval(previous: Int, recalled: Bool) -> Int {
            recalled ? min(previous * 2, 30) : max(previous / 2, 1)
        }
        ```

        代码块与表格都按真实行片段算，不能只数字符。
        """
        let (textView, coordinator, window) = makeEditor(text)
        defer { window.contentView = nil }
        let heights = coordinator.measuredHeights(of: textView, width: 220, previewLineLimit: 8)
        XCTAssertGreaterThan(heights.full, heights.preview)
        XCTAssertTrue(ChatBubbleLayout.exceedsPreview(fullHeight: heights.full, previewHeight: heights.preview))
    }

    /// 一张很高的表也要按行数计：表格是自绘的，高度不能只算正文文字。
    func testTallTableAloneOverflows() {
        var rows = ["| 情况 | 下一次 | 记录什么 |", "| --- | --- | --- |"]
        rows += (1...12).map { "| 第 \($0) 种 | 往后跳 | 记下线索 |" }
        let (textView, coordinator, window) = makeEditor(rows.joined(separator: "\n"))
        defer { window.contentView = nil }
        let heights = coordinator.measuredHeights(of: textView, width: 220, previewLineLimit: 8)
        XCTAssertGreaterThan(heights.full, heights.preview, "十几行的表比 8 行高")
        XCTAssertTrue(ChatBubbleLayout.exceedsPreview(fullHeight: heights.full, previewHeight: heights.preview))
    }

    /// 收起时内层那段看不见的正文不能再吃滚轮，否则面板滚不动，像卡住。
    func testCollapsedPreviewBlocksInnerScrollWheel() {
        let (textView, coordinator, window) = makeEditor("一\n二")
        defer { window.contentView = nil }
        let heights = coordinator.measuredHeights(of: textView, width: 220, previewLineLimit: 8)
        let measurement = EditorContentMeasurement(
            width: 220, fullHeight: heights.full, previewHeight: heights.preview
        )
        let scroll = EditorPreviewScrollView()

        coordinator.publishMeasurement(
            measurement, previewLineLimit: 8, collapsed: true, scrollView: scroll
        )
        XCTAssertTrue(scroll.blocksVerticalWheel, "收起时滚轮交给外层面板")

        coordinator.publishMeasurement(
            measurement, previewLineLimit: 8, collapsed: false, scrollView: scroll
        )
        XCTAssertFalse(scroll.blocksVerticalWheel, "展开后内层照常滚")
    }
}

/// 展开状态：只在内存里，按消息 id 隔离，换会话要清掉对不上的。
@MainActor
final class Issue102LongReplyStateTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var app: AppState!

    override func setUpWithError() throws {
        vault = TempVault("issue102-long")
        db = try AppDatabase.makeInMemory()
        app = AppState(repo: vault.repo(db))
    }

    override func tearDown() {
        app = nil
        db = nil
        vault = nil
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

    func testExpansionIsPerMessage() {
        let noteID = makeNote("两条回答")
        let base = AIMessage.now()
        _ = try? app.aiStore.save([
            AIMessage(id: "q", at: base, role: AIMessage.roleUser, content: "问"),
            AIMessage(id: "a1", at: base + 1, role: AIMessage.roleAssistant, content: "一"),
            AIMessage(id: "a2", at: base + 2, role: AIMessage.roleAssistant, content: "二"),
        ], noteID: noteID)
        app.loadAIConversation()

        app.toggleAIExpansion("a1")
        XCTAssertTrue(app.aiExpandedMessages.contains("a1"))
        XCTAssertFalse(app.aiExpandedMessages.contains("a2"), "展开一条不影响另一条")

        app.toggleAIExpansion("a1")
        XCTAssertFalse(app.aiExpandedMessages.contains("a1"), "再点一次收起")
        XCTAssertTrue(app.aiExpandedMessages.isEmpty)
    }

    func testSwitchingNotesDropsExpansionsFromTheOtherConversation() {
        let first = makeNote("第一篇")
        let base = AIMessage.now()
        _ = try? app.aiStore.save([
            AIMessage(id: "first-a", at: base, role: AIMessage.roleAssistant, content: "一"),
        ], noteID: first)
        app.loadAIConversation()
        app.toggleAIExpansion("first-a")
        XCTAssertTrue(app.aiExpandedMessages.contains("first-a"))

        let second = makeNote("第二篇")
        _ = try? app.aiStore.save([
            AIMessage(id: "second-a", at: base, role: AIMessage.roleAssistant, content: "二"),
        ], noteID: second)
        app.loadAIConversation()

        XCTAssertTrue(app.aiExpandedMessages.isEmpty, "换到另一篇，上一份会话的展开记录要收掉")
    }

    func testClearingConversationDropsExpansions() {
        let noteID = makeNote("清空")
        let base = AIMessage.now()
        _ = try? app.aiStore.save([
            AIMessage(id: "clear-a", at: base, role: AIMessage.roleAssistant, content: "一"),
        ], noteID: noteID)
        app.loadAIConversation()
        app.toggleAIExpansion("clear-a")

        app.clearAIConversation()
        XCTAssertTrue(app.aiExpandedMessages.isEmpty, "清空会话后不该凭空展开一条旧回答")
    }
}
