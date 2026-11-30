import AppKit
import XCTest
@testable import Silvics

/// issue #58 R4：在笔记 / 日记 / 剪藏编辑器里选中一段，AI tab 自动带上引用。
///
/// 三条规则各有用例：
/// 1. 防抖：连续拖选只报最后一次；
/// 2. 截断：长选区按会话证据上限（`AISettings.evidenceLimit`）截，界面能看出被截过；
/// 3. 不清空：选区被点掉不报，已有引用留着。
final class Issue58SelectionQuoteTests: XCTestCase {

    // MARK: - 纯判定

    func testSettledSelectionIsReported() {
        XCTAssertTrue(QuoteSelection.shouldReport(
            selection: NSRange(location: 0, length: 4), text: "稀疏重复优于集中突击", composing: false
        ))
    }

    func testEmptySelectionIsNotReported() {
        XCTAssertFalse(QuoteSelection.shouldReport(
            selection: NSRange(location: 2, length: 0), text: "稀疏重复", composing: false
        ))
    }

    func testWhitespaceOnlySelectionIsNotReported() {
        let text = "甲乙  丙"
        XCTAssertFalse(QuoteSelection.shouldReport(
            selection: (text as NSString).range(of: "   "), text: text, composing: false
        ))
    }

    func testComposingSelectionIsNotReported() {
        XCTAssertFalse(QuoteSelection.shouldReport(
            selection: NSRange(location: 0, length: 2), text: "稀疏重复", composing: true
        ))
    }

    func testOutOfBoundsSelectionIsNotReported() {
        XCTAssertFalse(QuoteSelection.shouldReport(
            selection: NSRange(location: 1, length: 99), text: "稀疏重复", composing: false
        ))
    }

    // MARK: - 编辑区：防抖与不清空

    @MainActor
    private func makeEditor(
        _ text: String,
        onTextSelection: @escaping (String) -> Void
    ) -> (EditorTextView, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 320))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 460, height: 320)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onCreateNote: { _ in nil },
            onOpenLink: { _ in },
            onTextSelection: onTextSelection
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        return (textView, coordinator)
    }

    @MainActor
    func testRapidSelectionChangesReportOnlyTheLastOne() {
        let text = "第一段文字\n第二段文字\n第三段文字"
        var reported: [String] = []
        let (textView, _) = makeEditor(text) { reported.append($0) }
        let ns = text as NSString

        textView.setSelectedRange(ns.range(of: "第一段"))
        textView.setSelectedRange(ns.range(of: "第二段"))
        textView.setSelectedRange(ns.range(of: "第三段文字"))

        let waited = expectation(description: "防抖窗口过去")
        DispatchQueue.main.asyncAfter(deadline: .now() + QuoteSelection.debounce + 0.25) { waited.fulfill() }
        wait(for: [waited], timeout: 2)

        XCTAssertEqual(reported, ["第三段文字"], "三次改动只报最后一次")
    }

    @MainActor
    func testCollapsingSelectionReportsNothing() {
        let text = "第一段文字\n第二段文字"
        var reported: [String] = []
        let (textView, _) = makeEditor(text) { reported.append($0) }
        let ns = text as NSString

        // 选中 → 点一下取消选择（光标落在原处）。取消那一拍不该报，否则会把已有引用清掉。
        textView.setSelectedRange(ns.range(of: "第一段"))
        textView.setSelectedRange(NSRange(location: 0, length: 0))

        let waited = expectation(description: "防抖窗口过去")
        DispatchQueue.main.asyncAfter(deadline: .now() + QuoteSelection.debounce + 0.25) { waited.fulfill() }
        wait(for: [waited], timeout: 2)

        XCTAssertEqual(reported, [], "选区清空不回报")
    }

    // MARK: - AppState：截断与不清空

    @MainActor
    private func makeApp(noteTitle: String = "稀疏重复优于集中突击") throws -> (AppState, Note) {
        let vault = TempVault("selection-quote")
        let repo = vault.repo(try AppDatabase.makeInMemory())
        let note = try repo.create(title: noteTitle)
        let app = AppState(repo: repo)
        app.loadAll(selectFirst: true)
        return (app, note)
    }

    @MainActor
    func testShortSelectionBecomesQuote() throws {
        let (app, note) = try makeApp()
        XCTAssertTrue(app.captureAutoQuote("  同样的总时长拆成多次  "))

        XCTAssertEqual(app.aiQuote?.noteID, note.id)
        XCTAssertEqual(app.aiQuote?.noteTitle, note.title)
        XCTAssertEqual(app.aiQuote?.text, "同样的总时长拆成多次", "首尾空白要 trim 掉")
        XCTAssertFalse(app.aiQuote?.wasTruncated ?? true)
    }

    @MainActor
    func testLongSelectionIsTruncatedToEvidenceLimit() throws {
        let (app, _) = try makeApp()
        let long = String(repeating: "间隔重复优于集中突击。", count: 1200)
        XCTAssertGreaterThan(long.count, AISettings.evidenceLimit)

        XCTAssertTrue(app.captureAutoQuote(long))
        let quote = try XCTUnwrap(app.aiQuote)

        XCTAssertTrue(quote.wasTruncated)
        XCTAssertTrue(quote.text.contains(AIContextBuilder.omittedMarker))
        XCTAssertGreaterThanOrEqual(quote.text.count, AISettings.evidenceLimit)
        XCTAssertLessThan(quote.text.count, long.count)
        // 头尾都保留，中间才是省略标记。
        XCTAssertTrue(quote.text.hasPrefix(String(long.prefix(100))))
        XCTAssertTrue(quote.text.hasSuffix(String(long.suffix(100))))
    }

    @MainActor
    func testEmptySelectionDoesNotClearExistingQuote() throws {
        let (app, _) = try makeApp()
        XCTAssertTrue(app.captureAutoQuote("先选中的这一段"))
        let kept = try XCTUnwrap(app.aiQuote)

        XCTAssertFalse(app.captureAutoQuote(""))
        XCTAssertFalse(app.captureAutoQuote("   "))
        XCTAssertEqual(app.aiQuote, kept, "选区清空不能把已有引用撤掉")
    }

    @MainActor
    func testSameSelectionIsNotRepublished() throws {
        let (app, _) = try makeApp()
        XCTAssertTrue(app.captureAutoQuote("同一段"))
        XCTAssertFalse(app.captureAutoQuote("同一段"), "同一段重复上报不再发一次 @Published")
    }

    @MainActor
    func testQuoteIsKeptUntilNoteChangesOrExplicitRemoval() throws {
        let (app, _) = try makeApp()
        XCTAssertTrue(app.captureAutoQuote("这一段"))
        XCTAssertNotNil(app.aiQuote)

        app.removeAIQuote()
        XCTAssertNil(app.aiQuote, "显式移除是清空的唯一出口之一")

        XCTAssertTrue(app.captureAutoQuote("再选一段"))
        app.loadAIConversation()
        XCTAssertNil(app.aiQuote, "换会话（换笔记）时清掉")
    }
}
