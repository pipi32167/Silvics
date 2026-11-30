import AppKit
import XCTest
@testable import Silvics

/// issue #58 R3：AI 回复里的 `[[标题]]` 要能点。
///
/// 两条不变量：
/// 1. 消息正文按编辑器同一套引用解析，产出可点区间（`wikiHitRects` + 悬空用虚线色靠 `resolvedKeys`）；
/// 2. 悬空目标不崩、不偷偷建笔记，只给一句可读提示。
final class Issue58AIConversationLinkTests: XCTestCase {

    // MARK: - 可点区间

    /// AI 气泡是只读视图：解析出区间，且只读视图里引用按普通点击就跳转（`opensOnPlainClick`）。
    @MainActor
    func testAssistantMessageExposesClickableWikiRange() {
        let text = "这套排法与 [[稀疏重复优于集中突击]] 一致。"
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 200))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 360, height: 200)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [TextNormalizer.key("稀疏重复优于集中突击")],
            mentions: [],
            appearance: AppearanceSettings(),
            editable: false,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onCreateNote: { _ in nil },
            onOpenLink: { _ in },
            compact: true,
            autoHeight: true
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        coordinator.restyle(force: true)

        let expected = (text as NSString).range(of: "[[稀疏重复优于集中突击]]")
        XCTAssertEqual(textView.wikiHitRects.count, 1)
        XCTAssertEqual(textView.wikiHitRects.first?.0, expected)
        XCTAssertEqual(textView.wikiHitRects.first?.1, "稀疏重复优于集中突击")
        // 只读视图：普通点击就跳转，指针不按 ⌘ 也是手型。
        XCTAssertTrue(textView.currentCursorState().registersHandRects)
        XCTAssertEqual(
            WikiCursorState(commandHeld: false, overLink: true, opensOnPlainClick: true).cursor,
            .pointingHand
        )
    }

    // MARK: - 跳转与悬空

    @MainActor
    private func makeApp() throws -> (AppState, GRDBNoteRepository) {
        let vault = TempVault("ai-link")
        let repo = vault.repo(try AppDatabase.makeInMemory())
        return (AppState(repo: repo), repo)
    }

    @MainActor
    func testResolvedTargetSelectsNote() throws {
        let (app, _) = try makeApp()
        let target = try app.repo.create(title: "稀疏重复优于集中突击")
        _ = try app.repo.create(title: "无关的一篇")
        app.loadAll()
        app.select(app.summaries.first { $0.title == "无关的一篇" }?.id)

        app.openWikiLinkFromConversation("稀疏重复优于集中突击")

        XCTAssertEqual(app.current?.id, target.id)
        XCTAssertNil(app.statusMessage)
    }

    @MainActor
    func testDanglingTargetShowsHintAndCreatesNothing() throws {
        let (app, _) = try makeApp()
        _ = try app.repo.create(title: "稀疏重复优于集中突击")
        app.loadAll()
        let before = app.summaries.count

        app.openWikiLinkFromConversation("侯世达：Is there an ‘I’ in AI…")

        XCTAssertEqual(app.summaries.count, before, "悬空目标不该偷偷建笔记")
        XCTAssertEqual(app.statusMessage, "还没有《侯世达：Is there an ‘I’ in AI…》这篇笔记。")
    }

    @MainActor
    func testEmptyTargetIsIgnored() throws {
        let (app, _) = try makeApp()
        app.openWikiLinkFromConversation("   ")
        XCTAssertNil(app.statusMessage)
    }
}
