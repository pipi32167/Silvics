import AppKit
import XCTest
@testable import Silvics

/// issue #66：AI 面板的引用要随取消选中一起消失，但用户显式要的引用不能误删。
///
/// 两种来源的存活规则：
/// - 自动引用（选中即引用，`captureAutoQuote`）：选区没了就清掉；
/// - 显式引用（`⌘⇧Q`、从历史会话恢复）：只能手动移除，点正文/按方向键都不清。
///
/// 判定在 `QuoteSelection.change`（EditorKit，不碰 AppKit），这里同时测纯判定、
/// 来源标记的序列化兼容、AppState 的状态迁移，以及编辑区真选区走完防抖的整条链。
final class Issue66QuoteDeselectTests: XCTestCase {

    // MARK: - 纯判定

    func testCollapsedSelectionAsksForClear() {
        XCTAssertEqual(QuoteSelection.change(
            selection: NSRange(location: 2, length: 0), text: "稀疏重复", composing: false
        ), .cleared, "点一下取消选择要报出去，否则引用卡片留在右栏")
    }

    func testCaretAtEndOfTextAsksForClear() {
        let text = "稀疏重复"
        XCTAssertEqual(QuoteSelection.change(
            selection: NSRange(location: (text as NSString).length, length: 0),
            text: text, composing: false
        ), .cleared)
    }

    func testCollapsedSelectionWhileComposingIsIgnored() {
        XCTAssertEqual(QuoteSelection.change(
            selection: NSRange(location: 2, length: 0), text: "稀疏重复", composing: true
        ), .ignore, "组字期间选区每一拍都在动，不能当成取消选中")
    }

    func testNegativeLocationIsIgnored() {
        XCTAssertEqual(QuoteSelection.change(
            selection: NSRange(location: NSNotFound, length: 0), text: "稀疏重复", composing: false
        ), .ignore)
    }

    // MARK: - 来源标记：序列化与旧会话兼容

    func testLegacyQuoteWithoutSourceDecodesAsExplicit() throws {
        // issue #58 时期写进 `ai/*.jsonl` 的引用没有 `source` 这个键。
        let json = #"{"noteID":"n1","noteTitle":"稀疏重复优于集中突击","text":"同样的总时长"}"#
        let quote = try JSONDecoder().decode(AIQuote.self, from: Data(json.utf8))
        XCTAssertEqual(quote.source, .explicit, "旧会话里的引用是用户当时提交的，不能被当成会自动消失的那种")
        XCTAssertEqual(quote.text, "同样的总时长")
    }

    func testQuoteSourceSurvivesRoundTrip() throws {
        for source in [AIQuote.Source.selection, .explicit] {
            let quote = AIQuote(noteID: "n1", noteTitle: "标题", text: "正文", source: source)
            let data = try JSONEncoder().encode(quote)
            XCTAssertEqual(try JSONDecoder().decode(AIQuote.self, from: data), quote)
        }
    }

    func testMessageWithQuoteDecodesWhenSourceMissing() throws {
        // 整条消息（而不只是引用）也要能读旧行：`AIMessage` 里的 `quote` 走的是同一个解码器。
        // `evidences` 在 `AIMessage` 里非可选：老会话文件里每条都有这个键（编码总会写），
        // 夹具照真实格式给空数组。
        let json = #"{"id":"m1","at":1,"role":"user","content":"问","evidences":[],"#
            + #""quote":{"noteID":"n1","noteTitle":"标题","text":"正文"}}"#
        let message = try JSONDecoder().decode(AIMessage.self, from: Data(json.utf8))
        XCTAssertEqual(message.quote?.source, .explicit)
    }

    // MARK: - AppState：取消选中清自动引用、留显式引用

    @MainActor
    private func makeApp(noteTitle: String = "稀疏重复优于集中突击") throws -> (AppState, Note) {
        let vault = TempVault("quote-deselect")
        let repo = vault.repo(try AppDatabase.makeInMemory())
        let note = try repo.create(title: noteTitle)
        let app = AppState(repo: repo)
        app.loadAll(selectFirst: true)
        return (app, note)
    }

    @MainActor
    func testDeselectClearsAutoQuote() throws {
        let (app, _) = try makeApp()
        XCTAssertTrue(app.captureAutoQuote("同样的总时长拆成多次"))
        XCTAssertEqual(app.aiQuote?.source, .selection)

        XCTAssertTrue(app.captureAutoQuote(nil), "选区没了要清掉自动引用")
        XCTAssertNil(app.aiQuote)
    }

    @MainActor
    func testDeselectClearsQuoteReportedAsBlank() throws {
        let (app, _) = try makeApp()
        XCTAssertTrue(app.captureAutoQuote("同样的总时长拆成多次"))

        XCTAssertTrue(app.captureAutoQuote("   "), "只有空白的回报等同选区消失")
        XCTAssertNil(app.aiQuote)
    }

    @MainActor
    func testDeselectKeepsExplicitQuote() throws {
        let (app, note) = try makeApp()
        // 显式引用：`⌘⇧Q`（`captureQuoteFromEditor`）与从历史会话恢复的引用都是这个来源。
        app.aiQuote = AIQuote(noteID: note.id, noteTitle: note.title, text: "用户点名的这一段", source: .explicit)

        XCTAssertFalse(app.captureAutoQuote(nil), "显式引用不因取消选中而清掉")
        XCTAssertEqual(app.aiQuote?.text, "用户点名的这一段")
        XCTAssertEqual(app.aiQuote?.source, .explicit)

        app.removeAIQuote()
        XCTAssertNil(app.aiQuote, "显式引用只能手动移除")
    }

    @MainActor
    func testDeselectWithoutQuoteChangesNothing() throws {
        let (app, _) = try makeApp()
        XCTAssertFalse(app.captureAutoQuote(nil), "没有引用时取消选中不发一次 @Published")
        XCTAssertNil(app.aiQuote)
    }

    @MainActor
    func testSelectingAgainAfterDeselectPublishesAgain() throws {
        let (app, _) = try makeApp()
        XCTAssertTrue(app.captureAutoQuote("第一段"))
        XCTAssertTrue(app.captureAutoQuote(nil))
        // 清空后同一段再选一次要重新报：`aiQuote` 已经是 nil，不存在「和上次一样」。
        XCTAssertTrue(app.captureAutoQuote("第一段"))
        XCTAssertEqual(app.aiQuote?.text, "第一段")
    }

    // MARK: - 编辑区：真选区走完防抖

    /// 纯 `EditorTextView`：不建窗口、不挂滚动视图、不碰 SwiftUI。
    ///
    /// 建窗口会让 AppKit 起隐式动画（滚动条淡入淡出 / 窗口切换），测试宿主不泵 runloop，
    /// 后台 user-interactive 线程会永久停在 `-[NSAnimation _runBlocking]`（实测整轮测试卡死）。
    /// 选区上报只用到「文本视图 + 协调器」，用不着窗口。
    @MainActor
    private func makeEditor(
        _ text: String,
        onTextSelection: @escaping (String?) -> Void
    ) -> (EditorTextView, NoteEditorView.Coordinator) {
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 460, height: 320)
        textView.textContainer?.widthTracksTextView = true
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
        // `attach` 才把 textView 挂到协调器上（`scheduleQuoteReport` 读的就是它）。
        // 滚动视图只作为 attach 的入参，不进窗口、不显示：没有显示就不会有滚动条动画。
        coordinator.attach(
            textView: textView,
            scrollView: NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 320))
        )
        return (textView, coordinator)
    }

    /// 改选区，并让协调器走一次「选区变了」的同一条入口。
    ///
    /// `textViewDidChangeSelection` 就是 `scheduleQuoteReport` 的入口（`EditorTextView` 的代理回调）。
    /// 没有窗口时 AppKit 不一定替我们投这一拍，所以直接喂它：断言只依赖产品逻辑。
    @MainActor
    private func select(
        _ range: NSRange, in textView: EditorTextView, coordinator: NoteEditorView.Coordinator
    ) {
        textView.setSelectedRange(range)
        coordinator.textViewDidChangeSelection(Notification(
            name: NSTextView.didChangeSelectionNotification, object: textView
        ))
    }

    /// 等防抖窗口过去再让主线程把定时器跑完。
    @MainActor
    private func settle() {
        let waited = expectation(description: "防抖窗口过去")
        DispatchQueue.main.asyncAfter(deadline: .now() + QuoteSelection.debounce + 0.25) { waited.fulfill() }
        wait(for: [waited], timeout: 2)
    }

    @MainActor
    func testSelectionThenCollapseClearsAutoQuote() throws {
        let (app, _) = try makeApp()
        let text = "第一段文字\n第二段文字"
        let (textView, coordinator) = makeEditor(text) { app.captureAutoQuote($0) }
        let ns = text as NSString

        select(ns.range(of: "第一段"), in: textView, coordinator: coordinator)
        settle()
        XCTAssertEqual(app.aiQuote?.text, "第一段")
        XCTAssertEqual(app.aiQuote?.source, .selection)

        // 点别处 / 按方向键：选区塌陷，光标落在原处。
        select(NSRange(location: 0, length: 0), in: textView, coordinator: coordinator)
        settle()
        XCTAssertNil(app.aiQuote, "取消选中后引用跟着消失")
    }

    @MainActor
    func testRepeatedClearReportsOnce() throws {
        let (app, _) = try makeApp()
        XCTAssertTrue(app.captureAutoQuote("同样的总时长拆成多次"))
        XCTAssertTrue(app.captureAutoQuote(nil))
        XCTAssertFalse(app.captureAutoQuote(nil), "已经清掉了，下一拍不再发 @Published")
        XCTAssertNil(app.aiQuote)
    }

    @MainActor
    func testExplicitQuoteSurvivesRealCollapse() throws {
        let (app, note) = try makeApp()
        let text = "第一段文字\n第二段文字"
        let (textView, coordinator) = makeEditor(text) { app.captureAutoQuote($0) }
        let ns = text as NSString

        // 真顺序：先选中（自动引用）→ 按 ⌘⇧Q 把它改写成显式引用 → 点回正文让选区塌陷。
        select(ns.range(of: "第一段"), in: textView, coordinator: coordinator)
        settle()
        XCTAssertEqual(app.aiQuote?.source, .selection, "选中先产生自动引用")

        app.aiQuote = AIQuote(
            noteID: note.id, noteTitle: note.title, text: "用户点名的这一段", source: .explicit
        )
        select(NSRange(location: 0, length: 0), in: textView, coordinator: coordinator)
        settle()

        XCTAssertEqual(app.aiQuote?.text, "用户点名的这一段", "显式引用不因取消选中而消失")
        XCTAssertEqual(app.aiQuote?.source, .explicit)
    }
}
