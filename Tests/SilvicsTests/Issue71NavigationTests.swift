import AppKit
import XCTest
@testable import Silvics

/// 笔记页面的返回 / 前进（issue #71 第 4 项）。
///
/// 用户原话：「打开别的笔记以后要能回上一页，还要回到离开时的位置」。
/// 这组用例守住 `AppState` 那一侧的四件事：
/// 1. 切笔记记一条，回退 / 前进按顺序走，到头就停。
/// 2. 回退之后再选新笔记，前进栈被截断。
/// 3. 历史里的笔记被删掉，回退跳过它，不崩。
/// 4. 回退到某篇时下发的位置就是离开时记下的滚动位置与插入点，id 每次递增。
@MainActor
final class Issue71NavigationTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue71-navigation")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        // 列表栏偏好写独立 suite，不碰真实 UserDefaults。
        ListPaneSettings.store = UserDefaults(suiteName: "silvics-issue71-nav-\(UUID().uuidString)")!
    }

    override func tearDown() {
        ListPaneSettings.store = .standard
        repo = nil
        db = nil
        vault = nil
    }

    private func makeNote(_ title: String) throws -> Note {
        try repo.create(title: title)
    }

    // MARK: - 1. 记一条，退回与前进

    func testSelectRecordsAndBackForwardWalkTheChain() throws {
        let a = try makeNote("甲")
        let b = try makeNote("乙")
        let c = try makeNote("丙")
        let app = AppState(repo: repo)

        XCTAssertFalse(app.canGoBack)
        XCTAssertFalse(app.canGoForward)

        app.select(a.id)
        app.select(b.id)
        app.select(c.id)

        XCTAssertEqual(app.selection, c.id)
        XCTAssertTrue(app.canGoBack)
        XCTAssertFalse(app.canGoForward, "刚切到最新一篇，没有可前进的地方")

        app.goBack()
        XCTAssertEqual(app.selection, b.id)
        XCTAssertEqual(app.current?.id, b.id, "回退要真的把正文加载出来")
        app.goBack()
        XCTAssertEqual(app.selection, a.id)
        XCTAssertFalse(app.canGoBack, "到最早一篇就停")
        XCTAssertTrue(app.canGoForward)

        app.goForward()
        XCTAssertEqual(app.selection, b.id)
        XCTAssertEqual(app.current?.id, b.id)
    }

    // MARK: - 2. 回退之后选新笔记，前进栈截断

    func testSelectAfterGoBackTruncatesForwardStack() throws {
        let a = try makeNote("甲")
        let b = try makeNote("乙")
        let c = try makeNote("丙")
        let d = try makeNote("丁")
        let app = AppState(repo: repo)

        app.select(a.id)
        app.select(b.id)
        app.select(c.id)
        app.goBack()
        XCTAssertEqual(app.selection, b.id)
        XCTAssertTrue(app.canGoForward)

        app.select(d.id)
        XCTAssertEqual(app.selection, d.id)
        XCTAssertFalse(app.canGoForward, "选新笔记要截断前进栈")
        XCTAssertTrue(app.canGoBack)
        app.goBack()
        XCTAssertEqual(app.selection, b.id, "回退目标是 B，不是被截断掉的 C")
    }

    // MARK: - 3. 历史里的笔记被删掉

    func testGoBackSkipsDeletedNote() throws {
        let a = try makeNote("甲")
        let b = try makeNote("乙")
        let c = try makeNote("丙")
        let app = AppState(repo: repo)

        app.select(a.id)
        app.select(b.id)
        app.select(c.id)

        try repo.delete(id: b.id)
        app.loadAll()

        app.goBack()
        XCTAssertEqual(app.selection, a.id, "跳过已删除的 B，落到更早的 A")
        XCTAssertEqual(app.current?.id, a.id)
    }

    func testGoBackWithEverythingDeletedDoesNothing() throws {
        let a = try makeNote("甲")
        let b = try makeNote("乙")
        let app = AppState(repo: repo)

        app.select(a.id)
        app.select(b.id)
        try repo.delete(id: a.id)
        try repo.delete(id: b.id)
        app.loadAll()

        let selectionBefore = app.selection
        app.goBack()
        XCTAssertEqual(app.selection, selectionBefore, "一条都去不了：什么都不做，不崩")
        XCTAssertNil(app.current)
        XCTAssertFalse(app.canGoBack)
        XCTAssertFalse(app.canGoForward, "去不了的条目要先清掉，按钮不能亮着却点了没反应")
    }

    // MARK: - 4. 位置恢复

    func testGoForwardRestoresViewportRecordedOnLeave() throws {
        let a = try makeNote("甲")
        let b = try makeNote("乙")
        let app = AppState(repo: repo)

        app.select(a.id)
        app.select(b.id)
        XCTAssertNil(app.viewportRestore, "普通切换不下发恢复指令")

        // 在乙里滚到 420、插入点 37，然后回退。
        app.updateViewport(scrollY: 420, caret: 37)
        app.goBack()
        XCTAssertEqual(app.selection, a.id)
        guard let toA = app.viewportRestore else {
            return XCTFail("回退要下发一条恢复指令")
        }
        XCTAssertEqual(toA.scrollY, 0)
        XCTAssertEqual(toA.caret, 0)

        app.goForward()
        XCTAssertEqual(app.selection, b.id)
        guard let toB = app.viewportRestore else {
            return XCTFail("前进要下发一条恢复指令")
        }
        XCTAssertEqual(toB.scrollY, 420, "回到离开时的滚动位置")
        XCTAssertEqual(toB.caret, 37, "回到离开时的插入点")
        XCTAssertGreaterThan(toB.id, toA.id, "id 每次递增，编辑器按它判「这条还没应用」")
    }

    func testBackAgainRestoresLaterViewport() throws {
        let a = try makeNote("甲")
        let b = try makeNote("乙")
        let app = AppState(repo: repo)

        app.select(a.id)
        app.select(b.id)
        app.updateViewport(scrollY: 100, caret: 3)
        app.goBack()
        // 在甲里换了位置，再前进回乙，然后回到甲：拿到的应是甲最后一次的位置。
        app.updateViewport(scrollY: 250, caret: 9)
        app.goForward()
        XCTAssertEqual(app.selection, b.id)
        app.goBack()
        XCTAssertEqual(app.viewportRestore?.scrollY, 250)
        XCTAssertEqual(app.viewportRestore?.caret, 9)
    }

    // MARK: - 5. 编辑器侧：把恢复指令真的落到滚动条与插入点上

    private let longText: String = {
        var text = ""
        for i in 0..<120 { text += "第\(i)行：甲乙丙丁。\n" }
        return text
    }()

    /// 建一套「滚动视图 + 编辑器 + Coordinator」。不进窗口：恢复只靠排版与 clipView。
    private func makeEditorHarness() -> (NoteEditorView.Coordinator, NSScrollView, EditorTextView) {
        var view = NoteEditorView(
            initialText: longText,
            text: longText,
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onCreateNote: { _ in nil },
            onOpenLink: { _ in }
        )
        // 接上回报回调：`attach` 只在有人听的时候才装滚动监听。
        view.onViewportChange = { _, _ in }

        let coordinator = view.makeCoordinator()
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder

        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.baseTextInset = NSSize(width: 28, height: 24)
        textView.textContainerInset = textView.baseTextInset
        textView.font = Theme.bodyFont
        // 正文高度写死：这个用例验的是「夹取 + 落位」，不重复测排版。
        textView.frame = NSRect(x: 0, y: 0, width: 400, height: 3000)
        textView.string = longText
        scrollView.documentView = textView

        coordinator.attach(textView: textView, scrollView: scrollView)
        return (coordinator, scrollView, textView)
    }

    func testViewportRestoreScrollsAndPlacesCaret() {
        let (coordinator, scrollView, textView) = makeEditorHarness()
        coordinator.applyViewportRestore(EditorViewportRestore(id: 1, scrollY: 240, caret: 120))
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))

        XCTAssertEqual(scrollView.contentView.bounds.origin.y, 240, accuracy: 2, "要回到离开时的滚动位置")
        XCTAssertEqual(textView.selectedRange().location, 120, "要回到离开时的插入点")
        XCTAssertEqual(textView.selectedRange().length, 0)
    }

    func testViewportRestoreClampsOutOfRangeValues() {
        let (coordinator, scrollView, textView) = makeEditorHarness()
        let caret = (longText as NSString).length + 999
        coordinator.applyViewportRestore(EditorViewportRestore(id: 2, scrollY: 99_999, caret: caret))
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))

        // 正文实际排完的高度会自己缩回去，所以在这里现算底部，而不是拿写死的 3000。
        let clip = scrollView.contentView
        let expectedMax = max(0, textView.frame.height - clip.bounds.height)
        XCTAssertLessThan(expectedMax, 99_999, "先保证这个用例真的碰到了夹取")
        XCTAssertEqual(clip.bounds.origin.y, expectedMax, accuracy: 2, "超出正文底部的偏移要夹住")
        XCTAssertEqual(textView.selectedRange().location, (longText as NSString).length, "超出正文长度的插入点要夹住")
    }

    func testSameRestoreIDIsAppliedOnlyOnce() {
        let (coordinator, scrollView, _) = makeEditorHarness()
        let restore = EditorViewportRestore(id: 3, scrollY: 300, caret: 40)
        coordinator.applyViewportRestore(restore)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(scrollView.contentView.bounds.origin.y, 300, accuracy: 2)

        // 用户自己又滚走了：同一条指令不能再来一次把他拍回去。
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: 60))
        scrollView.reflectScrolledClipView(clip)
        coordinator.applyViewportRestore(restore)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(scrollView.contentView.bounds.origin.y, 60, accuracy: 2, "同一个 id 只应用一次")
    }
}
