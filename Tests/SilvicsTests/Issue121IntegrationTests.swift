import AppKit
import XCTest
@testable import Silvics

/// issue #121 集成：真实 `AppState` / 存储 / 草稿 / 右栏请求 / 编辑器与浮层接线。
///
/// 覆盖 R01–R06 的交界处：选区工具栏 → 就地输入 → 草稿与保存 → 重新打开、
/// 已有批注查看与编辑、只读剪藏共用入口、重新关联、搜索与导出数据、重试与切换。
@MainActor
final class Issue121IntegrationTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!

    override func setUpWithError() throws {
        vault = TempVault("issue121-integration")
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

    // MARK: - 夹具

    @discardableResult
    private func makeSource(_ title: String, body: String) throws -> Note {
        var note = Note.draft(title: title)
        note.body = body
        return try repo.save(note)
    }

    private func captureAnchor(for source: Note, quote: String, in body: String? = nil) throws -> AnnotationAnchor {
        let text = body ?? source.body
        let range = (text as NSString).range(of: quote)
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到引文：\(quote)")
        return try XCTUnwrap(AnnotationAnchor.capture(
            in: text, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    private func selection(_ source: Note, quote: String, in body: String? = nil) throws -> AnnotationSelection {
        let text = body ?? source.body
        let range = (text as NSString).range(of: quote)
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到引文：\(quote)")
        return try XCTUnwrap(AnnotationSelection.capture(
            text: text, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    private func showToolbar(_ controller: AnnotationPopoverController, selection: AnnotationSelection) {
        controller.showToolbar(
            selection: selection,
            anchorRect: NSRect(x: 120, y: 240, width: 120, height: 20),
            viewportWidth: 640,
            visibleFrame: NSRect(x: 0, y: 0, width: 1280, height: 800),
            returnFocus: nil
        )
    }

    /// 真实 `NoteEditorView` 接线：条目与动作都走 `AnnotationEditorBridge`，用真实 `AppState`。
    private func makeLiveEditor(
        note: Note,
        text: String? = nil,
        editable: Bool = true,
        showsSource: Bool = false,
        onViewportChange: ((CGFloat, Int) -> Void)? = nil
    ) -> (textView: EditorTextView, coordinator: NoteEditorView.Coordinator, window: NSWindow, scroll: NSScrollView) {
        let sourceText = text ?? note.body
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 420))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = editable
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = sourceText

        var view = NoteEditorView(
            initialText: sourceText,
            text: sourceText,
            resolvedKeys: app.resolvedKeys,
            taskTable: app.taskRowTable,
            mentions: app.mentionDecorations(),
            annotationAnchors: app.annotationAnchors(forSource: note.id),
            annotationItems: AnnotationEditorBridge.items(app: app, sourceId: note.id),
            annotationSourceId: note.id,
            annotationSourceTitle: note.title,
            annotationActions: AnnotationEditorBridge.actions(app: app),
            appearance: app.appearance,
            editable: editable,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in },
            onViewportChange: onViewportChange
        )
        if showsSource { view.showsSource = true }
        let coordinator = view.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        addTeardownBlock { [weak coordinator] in
            coordinator?.teardown()
            window.orderOut(nil)
        }
        return (textView, coordinator, window, scrollView)
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        at pointInView: NSPoint,
        in textView: EditorTextView,
        window: NSWindow,
        clickCount: Int = 1
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: textView.convert(pointInView, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: clickCount,
            pressure: 1
        ))
    }

    private func center(of range: NSRange, in textView: EditorTextView) throws -> NSPoint {
        let rect = try XCTUnwrap(textView.annotationSelectionRect(for: range), "取不到选区矩形")
        return NSPoint(x: rect.midX, y: rect.midY)
    }

    private func showToolbarFromEditor(
        quote: String,
        in text: String,
        editor: (textView: EditorTextView, coordinator: NoteEditorView.Coordinator, window: NSWindow, scroll: NSScrollView)
    ) throws -> (AnnotationPopoverController, NSRange) {
        let range = (text as NSString).range(of: quote)
        XCTAssertNotEqual(range.location, NSNotFound)
        editor.textView.setSelectedRange(range)
        let point = try center(of: range, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        return (popover, range)
    }

    private func waitForComposer(_ controller: AnnotationPopoverController) throws -> AnnotationComposerTextView {
        let deadline = Date().addingTimeInterval(1.5)
        while controller.composerTextView == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let composer = try XCTUnwrap(controller.composerTextView, "就地输入框应已建立")
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        return composer
    }

    private func keyEvent(
        _ characters: String,
        _ keyCode: UInt16,
        _ flags: NSEvent.ModifierFlags = [],
        window: NSWindow?
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window?.windowNumber ?? 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    // MARK: - R01–R04：真实选区 → 浮层 → 草稿 Esc/恢复 → 保存 → 重新打开 → 阅读位置

    func testR01R02R03R04LiveSelectionToolbarDraftSaveReopenAndPosition() throws {
        let body = "第一段。\n\n被选中的文字在这里。\n\n最后一段。"
        let source = try makeSource("集成选区原文", body: body)
        app.select(source.id)
        XCTAssertEqual(app.current?.id, source.id)

        let editor = makeLiveEditor(note: source)
        let scrollBefore = editor.scroll.contentView.bounds.origin
        let (popover, range) = try showToolbarFromEditor(quote: "被选中的文字", in: body, editor: editor)

        XCTAssertEqual(popover.mode, .toolbar)
        XCTAssertTrue(popover.isPanelVisible)
        XCTAssertTrue(popover.selection?.anchor.quote == "被选中的文字")
        XCTAssertEqual(popover.selection?.anchor.sourceId, source.id)
        XCTAssertTrue(editor.window.firstResponder === editor.textView, "工具栏不抢编辑区焦点")
        XCTAssertEqual(editor.scroll.contentView.bounds.origin, scrollBefore, "显示浮层不改阅读位置")
        XCTAssertTrue(try repo.annotations().isEmpty, "打开工具栏不建记录")
        XCTAssertNil(app.aiQuote, "打开工具栏不自动产生 AI 引用")

        // 点「批注」：打开输入框，不先落库；草稿走 storage。
        popover.enterComposerFromToolbar()
        XCTAssertEqual(popover.mode, .composer)
        XCTAssertTrue(popover.draft.isEmpty)
        XCTAssertTrue(try repo.annotations().isEmpty)
        let composer = try waitForComposer(popover)
        composer.insertText("暂存草稿", replacementRange: composer.selectedRange())
        waitUntil { composer.string == "暂存草稿" && popover.draft == "暂存草稿" }
        XCTAssertEqual(composer.string, "暂存草稿")
        XCTAssertEqual(popover.draft, "暂存草稿", "真实输入经 NSTextView 委托同步进草稿")

        // Esc：收起并保留本地草稿（真实 storage），不建记录。
        composer.keyDown(with: try keyEvent("\u{1b}", 53, window: composer.window))
        XCTAssertEqual(popover.mode, .hidden)
        XCTAssertTrue(try repo.annotations().isEmpty)
        let anchor = try XCTUnwrap(popover.selection?.anchor ?? AnnotationAnchor.capture(
            in: body, range: range, sourceId: source.id, sourceTitle: source.title
        ))
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchor)?.body, "暂存草稿")
        XCTAssertEqual(editor.textView.selectedRange(), range, "Esc 收起不改正文选区")
        XCTAssertEqual(editor.scroll.contentView.bounds.origin, scrollBefore, "Esc 收起不改阅读位置")
        XCTAssertTrue(editor.window.firstResponder === editor.textView, "Esc 收起后焦点回正文")

        // 重新打开同选区（新控制器，模拟切走/关掉再回来）：恢复草稿；⌘↩ 保存。
        let reopened = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { reopened.teardown() }
        let selection = try selection(source, quote: "被选中的文字")
        showToolbar(reopened, selection: selection)
        reopened.enterComposerFromToolbar()
        XCTAssertEqual(reopened.draft, "暂存草稿", "同一选区重新打开恢复草稿")
        let reopenedComposer = try waitForComposer(reopened)
        let restoredRange = NSRange(location: 0, length: (reopenedComposer.string as NSString).length)
        let line1 = "第一句做标题。正文带唯一词 [[集成目标]] #集成标签"
        reopenedComposer.insertText(line1, replacementRange: restoredRange)
        waitUntil { reopenedComposer.string == line1 && reopened.draft == line1 }
        XCTAssertEqual(reopenedComposer.string, line1, "真实输入落到输入框")
        XCTAssertEqual(reopened.draft, line1, "输入经 NSTextView 委托同步到控制器草稿（不直接填状态）")

        let beforeReturn = reopenedComposer.string
        reopenedComposer.keyDown(with: try keyEvent("\r", 36, window: reopenedComposer.window))
        let afterReturn = beforeReturn + "\n"
        waitUntil { reopenedComposer.string == afterReturn && reopened.draft == afterReturn }
        XCTAssertEqual(reopened.mode, .composer, "Enter 只换行不保存")
        XCTAssertEqual(reopenedComposer.string, afterReturn, "Enter 只在原文本末尾新增一个换行")
        XCTAssertEqual(reopened.draft, afterReturn, "换行后草稿同步更新")
        let line2 = "第二行"
        reopenedComposer.insertText(line2, replacementRange: reopenedComposer.selectedRange())
        let expectedBody = afterReturn + line2
        waitUntil { reopenedComposer.string == expectedBody && reopened.draft == expectedBody }
        XCTAssertEqual(reopenedComposer.string, expectedBody)
        XCTAssertEqual(reopened.draft, expectedBody)
        reopenedComposer.keyDown(with: try keyEvent("\r", 36, [.command], window: reopenedComposer.window))
        XCTAssertEqual(reopened.mode, .hidden, "⌘↩ 保存并收起")
        XCTAssertFalse(reopened.isPanelVisible)
        XCTAssertNotNil(editor.window.firstResponder, "保存后焦点有合理落点")

        let savedNotes = try repo.annotations()
        XCTAssertEqual(savedNotes.count, 1, "保存只建一条记录")
        let saved = try XCTUnwrap(savedNotes.first)
        XCTAssertEqual(saved.title, "第一句做标题")
        XCTAssertEqual(saved.body, expectedBody, "Markdown / 双链 / 标签原样保存")
        XCTAssertEqual(saved.annotationAnchor?.quote, "被选中的文字")
        XCTAssertEqual(saved.annotationAnchor?.location, range.location)
        XCTAssertEqual(saved.annotationAnchor?.length, range.length)
        XCTAssertNil(app.restoreAnnotationDraft(for: anchor), "保存成功清掉可恢复草稿")
        XCTAssertEqual(try repo.note(id: source.id)?.body, body, "批注不改原文")
        XCTAssertEqual(editor.scroll.contentView.bounds.origin, scrollBefore, "保存不改阅读位置")

        // 编辑器条目立即刷新：模拟 SwiftUI 重新传参后，真实 EditorTextView 有 1 个 mark。
        refreshLiveEditor(editor, note: try XCTUnwrap(try repo.note(id: source.id)))
        XCTAssertEqual(editor.textView.annotationMarks.map(\.id), [saved.id])

        // 重新打开同一选区写新批注：success 后提交标记还在，但新会话必须先清掉，否则直接返回旧批注。
        let second = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { second.teardown() }
        showToolbar(second, selection: selection)
        second.enterComposerFromToolbar()
        XCTAssertTrue(second.draft.isEmpty, "成功保存后再打开同一选区是新的空输入")
        second.updateDraft("第二条批注。内容不同。")
        guard case .saved(let secondId) = second.performSave() else {
            return XCTFail("重新打开同选区应允许新批注")
        }
        XCTAssertNotEqual(secondId, saved.id, "新会话产生新记录，不被旧提交标记挡住")
        XCTAssertEqual(try repo.annotations().count, 2)
        // 同一次输入会话重复保存不再建第二条
        XCTAssertNil(second.performSave())
        XCTAssertEqual(try repo.annotations().count, 2)

        // 按真实保存结果检索：命中正文与上下文，纯高亮不混入。
        app.selectModule(.annotation)
        app.applyScope(.annotation(.all))
        app.searchQuery = "唯一词"
        let rows = app.annotationRows()
        XCTAssertEqual(rows.map(\.id), [saved.id], "搜索只命中含关键词的那条新批注")
        XCTAssertTrue(rows.first?.matchedLabels.contains("命中正文") == true)
        XCTAssertTrue(rows.first?.searchContexts.contains {
            $0.field == .body && $0.context.contains("唯一词")
        } ?? false)
        XCTAssertEqual(app.visibleSummaries().map(\.id), rows.map(\.id))
    }


    /// 模拟 SwiftUI 在 `annotationNotes` 变化后把新条目传给同一个 `NoteEditorView`。
    private func refreshLiveEditor(
        _ editor: (textView: EditorTextView, coordinator: NoteEditorView.Coordinator, window: NSWindow, scroll: NSScrollView),
        note: Note
    ) {
        var fresh = EditorPaneFactory.noteEditor(app: app, note: note)
        fresh.textRevision = app.bodyRevision
        editor.coordinator.parent = fresh
        editor.coordinator.syncAnnotationItems()
    }

    private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 1.0) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    // MARK: - R03：组字期间不弹选区浮层，高亮隐藏，组字结束恢复

    func testR03CompositionHidesHighlightsAndBlocksToolbarUntilEnded() throws {
        let body = "开头。\n\n组字测试的引文。\n\n结尾。"
        let source = try makeSource("组字批注原文", body: body)
        let anchor = try captureAnchor(for: source, quote: "组字测试的引文")
        _ = try repo.createAnnotation(anchor: anchor, body: "组字时高亮要隐藏。")
        app.loadAll()
        app.select(source.id)

        let editor = makeLiveEditor(note: source)
        XCTAssertEqual(editor.textView.annotationMarks.count, 1)
        editor.textView.setSelectedRange(NSRange(location: (body as NSString).length, length: 0))
        editor.textView.setMarkedText(
            "ni",
            selectedRange: NSRange(location: 0, length: 0),
            replacementRange: editor.textView.selectedRange()
        )
        XCTAssertTrue(editor.textView.hasMarkedText())
        XCTAssertTrue(editor.textView.annotationMarks.isEmpty, "组字期间隐藏批注标记")
        XCTAssertTrue(editor.textView.annotationRanges.isEmpty)

        // 组字期间重算装饰也不把高亮按旧偏移画出来。
        editor.textView.refreshDecorationsDuringComposition()
        XCTAssertTrue(editor.textView.annotationMarks.isEmpty)
        XCTAssertTrue(editor.textView.annotationRanges.isEmpty)
        XCTAssertNotEqual(editor.coordinator.annotationPopover?.mode, .toolbar)

        editor.textView.unmarkText()
        waitUntil { editor.textView.annotationMarks.count == 1 }
        XCTAssertEqual(editor.textView.annotationMarks.count, 1, "组字结束后按正文恢复高亮")
        XCTAssertTrue(editor.textView.string.hasPrefix(body), "组字结束不破坏原正文")
    }

    // MARK: - R01：高亮独立立即保存、无选区/空白不误触

    func testR01HighlightSavesImmediatelyAndBlankSelectionDoesNothing() throws {
        let body = "第一段。\n\n另一段可高亮的文字。\n\n    \n\n最后一段。"
        let source = try makeSource("集成高亮原文", body: body)
        app.select(source.id)
        let editor = makeLiveEditor(note: source)

        // 无选区：菜单动作禁用，调用也不建记录、不弹输入。
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertFalse(editor.textView.canHighlightSelection)
        XCTAssertFalse(editor.textView.canAddAnnotationFromSelection)
        editor.textView.highlightSelection(nil)
        editor.textView.addAnnotation(nil)
        XCTAssertTrue(try repo.annotations().isEmpty)
        XCTAssertNotEqual(editor.coordinator.annotationPopover?.mode, .composer)

        // 空白选区：不显示工具栏，不建记录。
        let blankRange = (body as NSString).range(of: "    ")
        editor.textView.setSelectedRange(blankRange)
        let blankPoint = try center(of: blankRange, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: blankPoint, in: editor.textView, window: editor.window))
        XCTAssertFalse(editor.coordinator.annotationPopover?.isPanelVisible ?? false)
        XCTAssertFalse(editor.textView.canHighlightSelection)
        XCTAssertTrue(try repo.annotations().isEmpty)

        // 有效选区：高亮立即保存，不打开批注输入。
        let quote = "另一段可高亮的文字"
        let range = (body as NSString).range(of: quote)
        editor.textView.setSelectedRange(range)
        let point = try center(of: range, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        XCTAssertEqual(popover.mode, .toolbar)
        XCTAssertTrue(editor.textView.canHighlightSelection)
        editor.textView.highlightSelection(nil)
        XCTAssertEqual(popover.mode, .hidden, "高亮保存后收起工具栏")
        let notes = try repo.annotations()
        XCTAssertEqual(notes.count, 1)
        let highlight = try XCTUnwrap(notes.first)
        XCTAssertTrue(highlight.isPureHighlight, "高亮正文为空")
        XCTAssertEqual(highlight.annotationAnchor?.quote, quote)
        XCTAssertEqual(highlight.annotationAnchor?.location, range.location)
        XCTAssertFalse(popover.mode == .composer)
        XCTAssertEqual(try repo.note(id: source.id)?.body, body)

        // 同一选区重复点高亮：同一次动作重复提交只保留一条记录。
        let again = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { again.teardown() }
        showToolbar(again, selection: try selection(source, quote: quote))
        XCTAssertTrue(again.performHighlight())
        XCTAssertEqual(try repo.annotations().count, 1)
    }

    // MARK: - R02/R03：切换笔记/关闭暂存草稿、取消丢弃、保存失败重试

    func testR03SwitchAndCloseStashDraftCancelDiscardsAndFailureRetries() throws {
        let body = "开头。\n\n切换也要留草稿的一段。\n\n结尾。"
        let source = try makeSource("切换草稿原文", body: body)
        app.select(source.id)
        let chosen = try selection(source, quote: "切换也要留草稿的一段")

        let first = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { first.teardown() }
        showToolbar(first, selection: chosen)
        first.enterComposerFromToolbar()
        first.updateDraft("切走前草稿")
        first.teardown() // 切换笔记/关闭窗口时协调器收尾
        XCTAssertTrue(try repo.annotations().isEmpty)
        XCTAssertEqual(app.restoreAnnotationDraft(for: chosen.anchor)?.body, "切走前草稿",
                       "teardown 暂存到真实 storage，不静默丢")

        // 切到另一篇再切回来：草稿独立，仍能恢复。
        let other = try makeSource("另一篇", body: "另一篇正文。")
        app.select(other.id)
        app.select(source.id)
        let second = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { second.teardown() }
        showToolbar(second, selection: chosen)
        second.enterComposerFromToolbar()
        XCTAssertEqual(second.draft, "切走前草稿")
        second.updateDraft("不要的草稿")
        second.cancel()
        XCTAssertNil(app.restoreAnnotationDraft(for: chosen.anchor), "取消明确丢弃草稿")
        XCTAssertTrue(try repo.annotations().isEmpty, "取消不产生记录")

        // 保存失败：保留内容与草稿；同文本直接重试成功。
        let blocker = vault.url.appendingPathComponent("blocked-vault")
        try Data("x".utf8).write(to: blocker)
        var failingRepo = repo!
        failingRepo.vaultURL = blocker
        let failingApp = AppState(repo: failingRepo)
        failingApp.select(source.id)
        let failingActions = AnnotationEditorBridge.actions(app: failingApp)
        let failing = AnnotationPopoverController(actions: failingActions)
        addTeardownBlock { failing.teardown() }
        showToolbar(failing, selection: chosen)
        failing.enterComposerFromToolbar()
        failing.updateDraft("失败后要保留的正文。")
        let failed = failing.performSave()
        guard case .failed(let message) = failed else {
            return XCTFail("写盘失败应返回 failed：\(failed as Any)")
        }
        XCTAssertFalse(message.isEmpty)
        XCTAssertEqual(failing.mode, .composer, "失败不关输入框")
        XCTAssertEqual(failing.draft, "失败后要保留的正文。")
        XCTAssertTrue(failing.errorMessage?.isEmpty == false)
        XCTAssertTrue(try failingRepo.annotations().isEmpty)
        XCTAssertEqual(failingApp.restoreAnnotationDraft(for: chosen.anchor)?.body, "失败后要保留的正文。",
                       "失败草稿保留在 storage")

        failingRepo.vaultURL = vault.url
        failingApp.repo.vaultURL = vault.url
        guard case .saved = failing.performSave() else {
            return XCTFail("恢复写入后同样文本应直接重试成功")
        }
        XCTAssertEqual(try failingRepo.annotations().count, 1)
        XCTAssertEqual(try failingRepo.annotations().first?.body, "失败后要保留的正文。")
        XCTAssertEqual(failing.mode, .hidden)
        XCTAssertNil(failingApp.restoreAnnotationDraft(for: chosen.anchor))
    }

    // MARK: - R03：已有批注草稿保留起草基线，外部修改后重开仍按基线拦覆盖

    func testR03ExistingDraftKeepsOriginalBaseBodyAcrossExternalEdit() throws {
        let body = "开头。\n\n外部修改测试引文。\n\n结尾。"
        let source = try makeSource("草稿基线原文", body: body)
        let anchor = try captureAnchor(for: source, quote: "外部修改测试引文")
        let annotation = try repo.createAnnotation(anchor: anchor, body: "旧正文。", title: "原标题")
        app.loadAll()
        app.select(source.id)

        let editorViewport = NSRect(x: 0, y: 0, width: 1280, height: 800)
        let actions1 = AnnotationEditorBridge.actions(app: app)
        let first = AnnotationPopoverController(actions: actions1)
        addTeardownBlock { first.teardown() }
        let marks1 = AnnotationMarks.marks(
            items: AnnotationEditorBridge.items(app: app, sourceId: source.id),
            in: body, isComposing: false
        )
        let mark1 = try XCTUnwrap(marks1.first)
        first.showViewer(
            marks: [mark1],
            anchorRect: NSRect(x: 40, y: 80, width: 60, height: 18),
            viewportWidth: editorViewport.width,
            visibleFrame: editorViewport,
            returnFocus: nil
        )
        first.editExisting(mark1)
        XCTAssertEqual(first.draft, "旧正文。")
        XCTAssertEqual(first.target?.baseBody, "旧正文。")
        first.updateDraft("本地改了一半。")
        first.escape()
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "本地改了一半。")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.baseBody, "旧正文。")

        // 外部（同步 / 另一窗口）改了正文，再打开同一条批注准备继续写草稿。
        _ = try repo.updateAnnotation(id: annotation.id, body: "外部新正文。", title: "原标题")
        app.loadAll()
        app.select(source.id)
        let marks2 = AnnotationMarks.marks(
            items: AnnotationEditorBridge.items(app: app, sourceId: source.id),
            in: body, isComposing: false
        )
        let mark2 = try XCTUnwrap(marks2.first)
        let second = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { second.teardown() }
        second.showViewer(
            marks: [mark2],
            anchorRect: NSRect(x: 40, y: 80, width: 60, height: 18),
            viewportWidth: editorViewport.width,
            visibleFrame: editorViewport,
            returnFocus: nil
        )
        second.editExisting(mark2)
        XCTAssertEqual(second.draft, "本地改了一半。", "恢复草稿")
        XCTAssertEqual(second.target?.baseBody, "旧正文。", "基线取草稿记录的起草时正文，不取最新 mark")
        let result = second.performSave()
        guard case .failed(let message) = result else {
            return XCTFail("外部修改后旧草稿应被拦下：\(result as Any)")
        }
        XCTAssertTrue(message.contains("外部") || message.contains("没有覆盖"), message)
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "外部新正文。", "外部正文未被覆盖")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "本地改了一半。")
    }

    // MARK: - R04/R05：标记查看、编辑保留 ID、外部修改冲突与重新关联

    func testR04R05LiveMarkerViewerEditExistingAndRelinkThroughBridge() throws {
        let body = "开头。\n\n旧引文片段。\n\n结尾。"
        let source = try makeSource("集成编辑原文", body: body)
        let oldAnchor = try captureAnchor(for: source, quote: "旧引文片段")
        let annotation = try repo.createAnnotation(anchor: oldAnchor, body: "旧批注正文。")
        app.loadAll()
        app.select(source.id)
        // 避免 reveal 写真实 UserDefaults。
        app.aiSettings.panelTab = AISettings.PanelTab.annotations.rawValue

        let editor = makeLiveEditor(note: source)
        let mark = try XCTUnwrap(editor.textView.annotationMarks.first)
        XCTAssertEqual(mark.id, annotation.id)
        XCTAssertFalse(mark.isPureHighlight)
        let marker = try XCTUnwrap(editor.textView.annotationMarkerRects(for: mark).first)
        let markerPoint = NSPoint(x: marker.midX, y: marker.midY)
        editor.textView.mouseDown(with: try mouseEvent(.leftMouseDown, at: markerPoint, in: editor.textView, window: editor.window))
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: markerPoint, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        XCTAssertEqual(popover.mode, .viewer)
        XCTAssertEqual(popover.viewerMarks.map(\.id), [annotation.id])

        // 查看器「编辑」：走真实桥，同一 ID 保存，正文更新、原文不动。
        let viewerMark = try XCTUnwrap(popover.viewerMarks.first)
        popover.editExisting(viewerMark)
        XCTAssertEqual(popover.target?.annotationId, annotation.id)
        XCTAssertEqual(popover.target?.baseBody, "旧批注正文。")
        popover.updateDraft("新的批注正文。")
        guard case .saved(let editedId) = popover.performSave() else {
            return XCTFail("已有批注应保存成功")
        }
        XCTAssertEqual(editedId, annotation.id, "补写保留 ID")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "新的批注正文。")
        XCTAssertEqual(try repo.annotations().count, 1)
        XCTAssertEqual(try repo.note(id: source.id)?.body, body)
        XCTAssertEqual(app.annotationNotes.first { $0.id == annotation.id }?.body, "新的批注正文。")

        // 外部修改后，旧基线保存被拦下，草稿保留且映射成 .failed。
        let oldTarget = AnnotationSaveTarget.existing(
            id: annotation.id, anchor: oldAnchor, baseBody: "新的批注正文。"
        )
        _ = try repo.updateAnnotation(id: annotation.id, body: "外部改过的正文。", title: "外部标题")
        app.loadAll()
        app.select(source.id)
        let liveActions = AnnotationEditorBridge.actions(app: app)
        let conflict = try XCTUnwrap(liveActions.saveAnnotation)(oldTarget, "本地草稿覆盖。")
        guard case .failed(let conflictMessage) = conflict else {
            return XCTFail("外部修改应拒绝覆盖：\(conflict)")
        }
        XCTAssertTrue(conflictMessage.contains("外部") || conflictMessage.contains("没有覆盖"), conflictMessage)
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "外部改过的正文。")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.title, "外部标题")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "本地草稿覆盖。")

        // 重新关联：原文引文改掉后失锚，右键菜单/桥用当前选区重新绑定同一 ID。
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = "开头。\n\n甲段。\n\n新选中的引文。\n\n结尾。"
        _ = try repo.save(edited)
        app.loadAll()
        app.select(source.id)
        XCTAssertEqual(app.annotationPlacement(for: try XCTUnwrap(try repo.annotation(id: annotation.id))), .pendingRelocation)

        let relinkEditor = makeLiveEditor(note: try XCTUnwrap(try repo.note(id: source.id)))
        let newRange = (edited.body as NSString).range(of: "新选中的引文")
        relinkEditor.textView.setSelectedRange(newRange)
        XCTAssertTrue(relinkEditor.textView.performAnnotationRelink(annotationId: annotation.id))
        let relocated = try XCTUnwrap(try repo.annotation(id: annotation.id))
        XCTAssertEqual(relocated.id, annotation.id, "重新关联保留同一 ID")
        XCTAssertEqual(relocated.body, "外部改过的正文。", "正文不动")
        XCTAssertEqual(relocated.title, "外部标题", "标题不动")
        XCTAssertEqual(relocated.annotationAnchor?.quote, "新选中的引文")
        XCTAssertEqual(app.annotationPlacement(for: relocated), .located(newRange))

        // 歧义选区拒绝并保持原锚点（桥映射成 .failed）。
        let left = String(repeating: "左", count: AnnotationAnchor.contextLength)
        let right = String(repeating: "右", count: AnnotationAnchor.contextLength)
        let gap = String(repeating: "隔", count: 80)
        let ambiguousBody = left + "歧义引文" + right + gap + left + "歧义引文" + right
        edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = ambiguousBody
        _ = try repo.save(edited)
        app.loadAll()
        app.select(source.id)
        let secondRange = (ambiguousBody as NSString).range(of: "歧义引文", options: .backwards)
        let ambiguousAnchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: ambiguousBody, range: secondRange, sourceId: source.id, sourceTitle: source.title
        ))
        let before = try XCTUnwrap(try repo.annotation(id: annotation.id)?.annotationAnchor)
        let rejected = try XCTUnwrap(liveActions.relinkAnnotation)(annotation.id, ambiguousAnchor)
        guard case .failed(let relinkMessage) = rejected else {
            return XCTFail("歧义选区不能重新关联：\(rejected)")
        }
        XCTAssertTrue(relinkMessage.contains("多处") || relinkMessage.contains("唯一"), relinkMessage)
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.annotationAnchor, before, "歧义不改锚点")

        // 右栏定位请求：切页签并发聚焦请求，供右栏滚动到目标。
        try XCTUnwrap(liveActions.revealAnnotation)(annotation.id)
        XCTAssertEqual(app.aiPanel, .annotations)
        XCTAssertEqual(app.annotationFocusRequest?.id, annotation.id)
    }

    // MARK: - R05：重新关联只认当前来源的最新正文编辑器，不被其他窗口/焦点带偏

    private func makeWindowEditor(text: String, sourceId: String? = nil) -> (NSWindow, EditorTextView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.frame = NSRect(x: 0, y: 0, width: 420, height: 320)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text
        textView.annotationSourceId = sourceId
        window.orderFront(nil)
        return (window, textView)
    }

    func testR05RelocateFromCurrentSelectionUsesSourceEditorAndLatestBodyOnly() throws {
        let source = try makeSource("多窗口重新关联原文", body: "开头。\n\n旧引文。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "旧引文")
        let annotation = try repo.createAnnotation(anchor: anchor, body: "多窗口重新关联测试。")

        // 当前原文刚改了正文、还没到 500 ms 自动保存：重新关联必须先 flush 再按最新正文找编辑器。
        let editedBody = "开头。\n\n新选中的引文。\n\n结尾。"
        app.select(source.id)
        app.bodyDidChange(editedBody)
        // 先建错误窗口再建正确窗口：旧实现在窗口列表里会先碰到错误编辑器并提前返回它。
        let (decoyWindow, decoyEditor) = makeWindowEditor(text: "别的窗口正文。\n\n别的选区文字。", sourceId: "other-source")
        let (correctWindow, correctEditor) = makeWindowEditor(text: editedBody, sourceId: source.id)
        defer {
            correctWindow.orderOut(nil)
            decoyWindow.orderOut(nil)
        }
        let newRange = (editedBody as NSString).range(of: "新选中的引文")
        correctEditor.setSelectedRange(newRange)
        decoyEditor.setSelectedRange((decoyEditor.string as NSString).range(of: "别的选区文字"))
        // 错误焦点：另一个窗口是 key / 在窗口列表更靠前，且还有自己不相干的选区。
        decoyWindow.makeKeyAndOrderFront(nil)

        let result = app.relocateAnnotationFromSelection(id: annotation.id)
        guard case .saved(let relocated) = result else {
            return XCTFail("应只在当前来源最新正文的编辑器里取选区：\(result)")
        }
        XCTAssertEqual(relocated.id, annotation.id)
        XCTAssertEqual(relocated.annotationAnchor?.quote, "新选中的引文")
        XCTAssertEqual(try repo.note(id: source.id)?.body, editedBody, "重新关联前先把原文未保存修改落库")
        XCTAssertEqual(relocated.annotationAnchor?.sourceId, source.id)

        // 只有正文不匹配的窗口在：明确拒绝，绝不拿别的编辑器选区或改错原文。
        correctWindow.orderOut(nil)
        decoyEditor.setSelectedRange((decoyEditor.string as NSString).range(of: "别的选区文字"))
        var latestSource = try XCTUnwrap(try repo.note(id: source.id))
        latestSource.body = "开头。\n\n当前正文已被改得完全不同。\n\n结尾。"
        _ = try repo.save(latestSource)
        app.loadAll()
        app.select(source.id)
        _ = app.flushPendingSave()
        let beforeAnchor = try XCTUnwrap(try repo.annotation(id: annotation.id)?.annotationAnchor)
        let rejected = app.relocateAnnotationFromSelection(id: annotation.id)
        guard case .rejected = rejected else {
            return XCTFail("没有当前来源正文的编辑器时应拒绝：\(rejected)")
        }
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.annotationAnchor, beforeAnchor, "拒绝时不改锚点")
    }

    // MARK: - R05：同文不同来源 / 同文多选区必须按来源 ID 绑定，歧义拒绝

    func testR05RelocateBindsSourceIdAndRejectsAmbiguousEditors() throws {
        let title = "同文来源"
        let finalBody = "开头。\n\n同文新引文。\n\n结尾。"
        let sourceA = try makeSource("同文来源A", body: "开头。\n\n旧引文。\n\n结尾。")
        let sourceB = try makeSource(title, body: finalBody)
        let anchor = try captureAnchor(for: sourceA, quote: "旧引文")
        let annotation = try repo.createAnnotation(anchor: anchor, body: "同文不同来源测试。")
        var edited = try XCTUnwrap(try repo.note(id: sourceA.id))
        edited.body = finalBody
        _ = try repo.save(edited)
        app.loadAll()
        app.select(sourceA.id)

        // 窗口 1：同文的另一来源（B），自己的选区是「开头」；窗口 2：本来源 A，选区是「同文新引文」。
        let (decoyWindow, decoyEditor) = makeWindowEditor(text: finalBody, sourceId: sourceB.id)
        let (correctWindow, correctEditor) = makeWindowEditor(text: finalBody, sourceId: sourceA.id)
        defer {
            decoyWindow.orderOut(nil)
            correctWindow.orderOut(nil)
        }
        decoyEditor.setSelectedRange((finalBody as NSString).range(of: "开头"))
        let expectedRange = (finalBody as NSString).range(of: "同文新引文")
        correctEditor.setSelectedRange(expectedRange)
        decoyWindow.makeKeyAndOrderFront(nil)

        let result = app.relocateAnnotationFromSelection(id: annotation.id)
        guard case .saved(let relocated) = result else {
            return XCTFail("必须用绑定 A 来源的编辑器选区：\(result)")
        }
        XCTAssertEqual(relocated.id, annotation.id)
        XCTAssertEqual(relocated.annotationAnchor?.quote, "同文新引文")
        XCTAssertEqual(relocated.annotationAnchor?.location, expectedRange.location)
        XCTAssertEqual(relocated.annotationAnchor?.sourceId, sourceA.id)

        // 同一来源同时存在两个正文一致但选区不同的编辑器：歧义拒绝，不随意取首个。
        let (secondWindow, secondEditor) = makeWindowEditor(text: finalBody, sourceId: sourceA.id)
        let (thirdWindow, thirdEditor) = makeWindowEditor(text: finalBody, sourceId: sourceA.id)
        defer {
            secondWindow.orderOut(nil)
            thirdWindow.orderOut(nil)
        }
        secondEditor.setSelectedRange((finalBody as NSString).range(of: "开头"))
        thirdEditor.setSelectedRange((finalBody as NSString).range(of: "同文新引文"))
        let before = try XCTUnwrap(try repo.annotation(id: annotation.id)?.annotationAnchor)
        let ambiguous = app.relocateAnnotationFromSelection(id: annotation.id)
        guard case .rejected(let message) = ambiguous else {
            return XCTFail("同来源多编辑器/多选区应拒绝：\(ambiguous)")
        }
        XCTAssertTrue(message.contains("无法确定") || message.contains("多个窗口"), message)
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.annotationAnchor, before, "歧义不改锚点")
    }

    // MARK: - R04/R05：只读剪藏共用入口；来源删除保留独立批注

    func testR04R05ReadOnlyClipSharesSelectionBridgeAndKeepsClipBody() throws {
        let clip = try repo.createClip(ClipDraft(
            url: "https://example.com/annotation-clip",
            title: "只读剪藏原文",
            body: "剪藏第一段。\n\n只读剪藏的引文。\n\n剪藏尾段。"
        ))
        app.select(clip.id)
        XCTAssertFalse(app.isEditingClipBody, "剪藏默认只读")
        let editor = makeLiveEditor(note: clip, editable: false, showsSource: false)
        let quote = "只读剪藏的引文"
        let (popover, range) = try showToolbarFromEditor(quote: quote, in: clip.body, editor: editor)
        XCTAssertEqual(popover.mode, .toolbar)
        XCTAssertEqual(popover.selection?.anchor.sourceId, clip.id)
        XCTAssertEqual(editor.textView.selectedRange(), range, "只读区拖选保持有效")

        popover.enterComposerFromToolbar()
        XCTAssertEqual(popover.mode, .composer)
        popover.updateDraft("只读剪藏上的批注正文。")
        guard case .saved(let id) = popover.performSave() else {
            return XCTFail("只读剪藏选区应能保存批注")
        }
        let annotation = try XCTUnwrap(try repo.annotation(id: id))
        XCTAssertEqual(annotation.annotationAnchor?.sourceId, clip.id)
        XCTAssertEqual(annotation.body, "只读剪藏上的批注正文。")
        XCTAssertEqual(try repo.note(id: clip.id)?.body, clip.body, "批注不改剪藏正文")

        // 剪藏 Markdown 档（showsSource = true，只读）也共用同一入口。
        let markdown = makeLiveEditor(note: clip, editable: false, showsSource: true)
        let markdownPopover = try showToolbarFromEditor(quote: "剪藏第一段", in: clip.body, editor: markdown).0
        XCTAssertEqual(markdownPopover.mode, .toolbar)
        XCTAssertEqual(markdownPopover.selection?.anchor.sourceId, clip.id)

        // 删除来源后批注独立保留。
        try repo.delete(id: clip.id)
        app.loadAll()
        let kept = try XCTUnwrap(try repo.annotation(id: id))
        XCTAssertEqual(kept.annotationAnchor?.sourceTitle, "只读剪藏原文")
        XCTAssertEqual(app.annotationPlacement(for: kept), .sourceDeleted)
    }

    // MARK: - R06：搜索上下文、导出、转笔记与既有入口

    func testR06SearchKeepsEditorFocusSelectionAndDraftOnCurrentNote() throws {
        let body = "当前阅读的正文。\n\n选中的一段在这里。\n\n结尾。"
        let source = try makeSource("正在读的原文", body: body)
        let hit = try makeSource("命中来源笔记", body: "命中词正文。")
        app.select(source.id)
        let editor = makeLiveEditor(note: source)
        let range = (body as NSString).range(of: "选中的一段在这里")
        editor.textView.setSelectedRange(range)
        editor.window.makeFirstResponder(editor.textView)
        app.bodyDidChange(body + "\n未保存草稿")
        let draft = try XCTUnwrap(app.current?.body)

        app.searchQuery = "命中词"
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(app.visibleSummaries().map(\.id), [hit.id])
        XCTAssertEqual(app.selection, source.id, "输入搜索词不自动切走正在读的笔记")
        XCTAssertEqual(app.current?.id, source.id)
        XCTAssertEqual(app.current?.body, draft, "未保存草稿不被动掉")
        XCTAssertEqual(editor.textView.selectedRange(), range, "正文选区保留")
        XCTAssertTrue(editor.window.firstResponder === editor.textView, "焦点留在正文")

        // 明确选择命中项才换走，换走前先把未保存草稿落库。
        app.select(hit.id)
        XCTAssertEqual(app.selection, hit.id)
        XCTAssertEqual(try repo.note(id: source.id)?.body, draft)
    }

    func testR06SearchContextsAndExportAfterBridgeSave() throws {
        let source = try makeSource(
            "集成搜索来源标题很特别",
            body: "第一段。\n\n集成搜索引文片段在这里。\n\n最后一段。"
        )
        app.select(source.id)
        let chosen = try selection(source, quote: "集成搜索引文片段")
        let actions = AnnotationEditorBridge.actions(app: app)
        let marker = "唯一检索词 \(UUID().uuidString.prefix(8))"
        guard case .saved(let id) = try XCTUnwrap(actions.saveAnnotation)(
            .new(chosen.anchor),
            "第一句搜索批注标题。包含 \(marker) 与 #搜索标签"
        ) else {
            return XCTFail("批注应保存成功")
        }
        guard case .saved = try XCTUnwrap(actions.saveHighlight)(chosen.anchor) else {
            return XCTFail("高亮应保存成功")
        }

        app.selectModule(.annotation)
        app.applyScope(.annotation(.all))
        app.searchQuery = String(marker)
        let bodyRows = app.annotationRows()
        XCTAssertEqual(bodyRows.map(\.id), [id], "纯高亮不混入搜索结果")
        let bodyRow = try XCTUnwrap(bodyRows.first)
        XCTAssertTrue(bodyRow.matchedLabels.contains("命中正文"), "\(bodyRow.matchedLabels)")
        let bodyContext = try XCTUnwrap(bodyRow.searchContexts.first { $0.field == .body })
        XCTAssertTrue(bodyContext.context.contains(String(marker)), bodyContext.context)
        XCTAssertTrue(bodyRow.detail.hasPrefix("命中正文"), bodyRow.detail)

        app.searchQuery = "集成搜索来源标题"
        let sourceRows = app.annotationRows()
        XCTAssertEqual(sourceRows.map(\.id), [id])
        let sourceContext = try XCTUnwrap(sourceRows.first?.searchContexts.first { $0.field == .sourceTitle })
        XCTAssertTrue(sourceContext.context.contains("集成搜索来源标题"), sourceContext.context)

        // 导出按来源汇总保留该条批注与纯高亮。
        let all = try repo.annotations()
        let markdown = AnnotationExport.markdown(
            annotations: all,
            existingSources: [source.id: source.title]
        )
        XCTAssertTrue(markdown.contains("## 集成搜索来源标题很特别"), markdown)
        XCTAssertTrue(markdown.contains("第一句搜索批注标题"), markdown)
        XCTAssertTrue(markdown.contains("纯高亮"), markdown)

        // 独立打开 + 转笔记保留 ID 与出处。
        app.openAnnotation(id: id)
        XCTAssertEqual(app.current?.id, id)
        let converted = try XCTUnwrap(app.convertAnnotationToNote(id: id))
        XCTAssertEqual(converted.id, id)
        XCTAssertEqual(converted.type, NoteTypes.noteID)
    }

    // MARK: - 旧版入口共用 EditorPaneFactory 的动作与条目

    func testOldAndNewEditorFactoryShareLiveBridgeDraftsAndItems() throws {
        let body = "开头。\n\n工厂入口选中的文字。\n\n结尾。"
        let source = try makeSource("工厂接线原文", body: body)
        app.select(source.id)
        let view = EditorPaneFactory.noteEditor(app: app, note: source)
        XCTAssertNotNil(view.annotationActions?.loadDraft, "工厂把草稿读取接给新旧窗口")
        XCTAssertNotNil(view.annotationActions?.storeDraft)
        XCTAssertNotNil(view.annotationActions?.clearDraft)
        XCTAssertNotNil(view.annotationActions?.relinkAnnotation, "工厂把重新关联接给新旧窗口")

        let chosen = try selection(source, quote: "工厂入口选中的文字")
        guard let store = view.annotationActions?.storeDraft else { return XCTFail("缺少草稿写入") }
        let key = AnnotationPopoverDraftKey(selection: chosen)
        store(key, AnnotationPopoverDraftValue(body: "工厂草稿", baseBody: nil))
        XCTAssertEqual(app.restoreAnnotationDraft(for: chosen.anchor)?.body, "工厂草稿")
        view.annotationActions?.clearDraft?(key)
        XCTAssertNil(app.restoreAnnotationDraft(for: chosen.anchor))

        // 新建 → 工厂带出新条目与高亮。
        guard case .saved(let id) = (try XCTUnwrap(view.annotationActions?.saveHighlight))(chosen.anchor) else {
            return XCTFail("高亮失败")
        }
        let after = EditorPaneFactory.noteEditor(app: app, note: source)
        XCTAssertEqual(after.annotationItems.map(\.id), [id])
        XCTAssertEqual(after.annotationAnchors.count, 1)
        XCTAssertNotNil(after.annotationActions?.openAnnotation)
        XCTAssertNotNil(after.annotationActions?.revealAnnotation)
        XCTAssertNotNil(after.annotationActions?.askAI)
    }
}
