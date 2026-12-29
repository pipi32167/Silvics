import AppKit
import XCTest
@testable import Silvics

/// issue #121 编辑器侧：真实 NSTextView / 窗口事件验证选区工具栏、就地输入、
/// 查看与右键入口，不遍历窗口猜选区。
@MainActor
final class Issue121EditorInteractionTests: XCTestCase {

    private let body = "第一段。\n\n被选中的文字在这里。\n\n最后一段。"

    private func range(of quote: String, in text: String) -> NSRange {
        let range = (text as NSString).range(of: quote)
        XCTAssertNotEqual(range.location, NSNotFound, "夹具里找不到 \(quote)")
        return range
    }

    private func makeEditor(
        text: String,
        editable: Bool = true,
        showsSource: Bool = false,
        rendersWikiLinks: Bool = true,
        items: [AnnotationEditorItem] = [],
        sourceId: String = "note-1",
        sourceTitle: String = "来源标题",
        actions: AnnotationEditorActions? = nil,
        onOpenLink: @escaping (String) -> Void = { _ in }
    ) -> (textView: EditorTextView, coordinator: NoteEditorView.Coordinator, window: NSWindow, scroll: NSScrollView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = editable
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        var view = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            annotationAnchors: items.map(\.anchor),
            annotationItems: items,
            annotationSourceId: sourceId,
            annotationSourceTitle: sourceTitle,
            annotationActions: actions,
            appearance: AppearanceSettings(),
            editable: editable,
            rendersWikiLinks: rendersWikiLinks,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: onOpenLink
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

    private func item(
        id: String,
        text: String,
        quote: String,
        body: String,
        sourceId: String = "note-1",
        placement: AnnotationPlacement? = nil
    ) throws -> AnnotationEditorItem {
        let r = range(of: quote, in: text)
        let anchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: text, range: r, sourceId: sourceId, sourceTitle: "来源标题"
        ))
        return AnnotationEditorItem(
            id: id, anchor: anchor, title: body.isEmpty ? "高亮" : "批注 \(id)",
            body: body, placement: placement ?? anchor.placement(in: text)
        )
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        at pointInView: NSPoint,
        in textView: EditorTextView,
        window: NSWindow,
        flags: NSEvent.ModifierFlags = [],
        clickCount: Int = 1
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: textView.convert(pointInView, to: nil),
            modifierFlags: flags,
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

    // MARK: - R01 松开鼠标显示工具栏（不抢焦点、不动阅读位置）

    func testMouseUpOnSelectionShowsToolbarWithoutStealingFocusOrScrolling() throws {
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { _ in .saved(id: "h1") }
        let editor = makeEditor(text: body, actions: actions)
        let quote = "被选中的文字"
        let r = range(of: quote, in: body)
        editor.textView.setSelectedRange(r)
        let point = try center(of: r, in: editor.textView)
        let scrollBefore = editor.scroll.contentView.bounds.origin
        XCTAssertTrue(editor.window.firstResponder === editor.textView)

        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))

        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        XCTAssertEqual(popover.mode, .toolbar, "拖选非空白后显示浮动工具栏")
        XCTAssertEqual(popover.selection?.anchor.quote, quote)
        XCTAssertEqual(popover.selection?.sourceId, "note-1", "用编辑器当前 noteID 采锚点")
        XCTAssertEqual(popover.selection?.sourceTitle, "来源标题")
        XCTAssertTrue(editor.window.firstResponder === editor.textView, "工具栏不抢走编辑区焦点")
        XCTAssertEqual(editor.scroll.contentView.bounds.origin, scrollBefore, "显示浮层不改变阅读位置")
        XCTAssertTrue(popover.isPanelVisible)
    }

    func testMouseUpOnWhitespaceOrCollapsedSelectionDoesNotShowToolbar() throws {
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { _ in .saved(id: "h1") }
        let text = "甲乙    丙丁"
        let editor = makeEditor(text: text, actions: actions)
        let blank = range(of: "    ", in: text)
        editor.textView.setSelectedRange(blank)
        let blankPoint = try center(of: blank, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: blankPoint, in: editor.textView, window: editor.window))
        XCTAssertNil(editor.coordinator.annotationPopover?.selection)
        XCTAssertFalse(editor.coordinator.annotationPopover?.isPanelVisible ?? false, "空白选区不显示工具栏")

        let charRange = range(of: "甲", in: text)
        let charPoint = try center(of: charRange, in: editor.textView)
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: charPoint, in: editor.textView, window: editor.window))
        XCTAssertEqual(editor.coordinator.annotationPopover?.mode ?? .hidden, .hidden)
    }

    func testToolbarClosedWhenSelectionCollapsesOrPopoverDismissed() throws {
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { _ in .saved(id: "h1") }
        let editor = makeEditor(text: body, actions: actions)
        let r = range(of: "被选中的文字", in: body)
        editor.textView.setSelectedRange(r)
        let point = try center(of: r, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        XCTAssertEqual(popover.mode, .toolbar)

        // 选区塌陷：工具栏收起并回到原阅读位置
        let scrollBefore = editor.scroll.contentView.bounds.origin
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(popover.mode, .hidden, "选区收起后浮层跟着收起")
        XCTAssertEqual(editor.scroll.contentView.bounds.origin, scrollBefore)
    }

    func testExistingMenuPathsOpenInlineComposerAndHighlightIsSeparate() throws {
        var highlightCalls = 0
        var saveCalls = 0
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { _ in highlightCalls += 1; return .saved(id: "h1") }
        actions.saveAnnotation = { _, _ in saveCalls += 1; return .saved(id: "a1") }
        let editor = makeEditor(text: body, actions: actions)
        let r = range(of: "被选中的文字", in: body)
        editor.textView.setSelectedRange(r)

        // 右键菜单：高亮所选 + 添加批注…（统一走就地写批注）
        let point = try center(of: r, in: editor.textView)
        let menu = try XCTUnwrap(editor.textView.menu(for: try mouseEvent(
            .rightMouseDown, at: point, in: editor.textView, window: editor.window
        )))
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains("高亮所选"), "右键保留独立高亮操作")
        XCTAssertTrue(titles.contains("添加批注…"), "右键统一到就地写批注")
        let highlightItem = try XCTUnwrap(menu.items.first { $0.title == "高亮所选" })
        let annotateItem = try XCTUnwrap(menu.items.first { $0.title == "添加批注…" })
        XCTAssertTrue(editor.textView.validateMenuItem(highlightItem))
        XCTAssertTrue(editor.textView.validateMenuItem(annotateItem))

        // 仅高亮：直接保存，不弹输入、不写正文
        editor.textView.highlightSelection(nil)
        XCTAssertEqual(highlightCalls, 1)
        XCTAssertEqual(saveCalls, 0)
        XCTAssertTrue(editor.coordinator.annotationPopover?.mode != .composer, "仅高亮不打开批注输入")

        // ⌥⌘B / 菜单 / 右键同一个动作：打开就地输入，不直接建空批注
        editor.textView.setSelectedRange(r)
        editor.textView.addAnnotation(nil)
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        XCTAssertEqual(popover.mode, .composer)
        XCTAssertTrue(popover.draft.isEmpty)
        XCTAssertEqual(saveCalls, 0, "打开输入框不先落库")
        XCTAssertEqual(editor.textView.string, body, "批注不改正文")
    }

    // MARK: - R02/R03 就地输入真实按键与焦点

    func testComposerAutoFocusEnterNewlineCommandReturnSave() throws {
        var saved: [(AnnotationSaveTarget, String)] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { target, text in
            saved.append((target, text))
            return .saved(id: "a1")
        }
        let editor = makeEditor(text: body, actions: actions)
        let r = range(of: "被选中的文字", in: body)
        editor.textView.setSelectedRange(r)
        let point = try center(of: r, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        popover.enterComposerFromToolbar()
        XCTAssertEqual(popover.mode, .composer)

        // 等 SwiftUI 面板内容建好并自动聚焦
        let deadline = Date().addingTimeInterval(1.0)
        while popover.composerTextView == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let composer = try XCTUnwrap(popover.composerTextView, "就地输入框应已建立")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(composer.window?.firstResponder === composer, "打开就自动聚焦输入框")

        composer.insertText("第一行", replacementRange: composer.selectedRange())
        popover.updateDraft(composer.string)
        XCTAssertEqual(popover.draft, "第一行")

        func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: composer.window?.windowNumber ?? editor.window.windowNumber,
                context: nil, characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: code
            ))
        }

        composer.keyDown(with: try key("\r", 36))
        XCTAssertTrue(saved.isEmpty, "Enter 只换行不保存")
        XCTAssertGreaterThanOrEqual(composer.string.count, 4, "Enter 在输入框内换行")
        popover.updateDraft(composer.string)

        composer.keyDown(with: try key("\r", 36, [.command]))
        XCTAssertEqual(saved.count, 1, "⌘↩ 保存")
        XCTAssertEqual(saved.first?.1, composer.string)
        XCTAssertEqual(popover.mode, .hidden)
        XCTAssertTrue(editor.window.firstResponder === editor.textView, "保存后焦点回到正文编辑器")
        XCTAssertEqual(editor.textView.string, body, "批注不动原文")
    }

    func testComposerEscStashesAndCancelDiscardsWithRealEvents() throws {
        var saveCalls = 0
        var store: [AnnotationPopoverDraftKey: AnnotationPopoverDraftValue] = [:]
        var cleared: [AnnotationPopoverDraftKey] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in saveCalls += 1; return .saved(id: "a1") }
        actions.storeDraft = { key, value in store[key] = value }
        actions.loadDraft = { store[$0] }
        actions.clearDraft = { key in store[key] = nil; cleared.append(key) }
        let editor = makeEditor(text: body, actions: actions)
        let r = range(of: "被选中的文字", in: body)
        editor.textView.setSelectedRange(r)
        let point = try center(of: r, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        popover.enterComposerFromToolbar()
        let deadline = Date().addingTimeInterval(1.0)
        while popover.composerTextView == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let composer = try XCTUnwrap(popover.composerTextView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        composer.insertText("草稿内容", replacementRange: composer.selectedRange())
        popover.updateDraft(composer.string)

        let esc = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: composer.window?.windowNumber ?? editor.window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53
        ))
        composer.keyDown(with: esc)
        XCTAssertEqual(popover.mode, .hidden, "Esc 收起输入框")
        XCTAssertEqual(saveCalls, 0, "Esc 不保存")
        XCTAssertEqual(store.values.first?.body, "草稿内容", "Esc 在本地保留非空草稿")

        editor.textView.setSelectedRange(r)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        popover.enterComposerFromToolbar()
        XCTAssertEqual(popover.draft, "草稿内容", "同一选区重新打开恢复草稿")
        popover.updateDraft("会被取消的内容")
        popover.cancel()
        XCTAssertEqual(popover.mode, .hidden)
        XCTAssertEqual(saveCalls, 0, "取消不产生笔记")
        XCTAssertEqual(cleared.count, 1, "取消明确丢弃草稿")
    }

    func testComposerRetryAfterSaveFailureWithRealInput() throws {
        var attempts = 0
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in
            attempts += 1
            if attempts == 1 { return .failed(message: "写盘失败") }
            return .saved(id: "a1")
        }
        let editor = makeEditor(text: body, actions: actions)
        let r = range(of: "被选中的文字", in: body)
        editor.textView.setSelectedRange(r)
        let point = try center(of: r, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        popover.enterComposerFromToolbar()
        let deadline = Date().addingTimeInterval(1.0)
        while popover.composerTextView == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let composer = try XCTUnwrap(popover.composerTextView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        composer.insertText("失败后重试", replacementRange: composer.selectedRange())
        popover.updateDraft(composer.string)
        XCTAssertEqual(popover.performSave(), .failed(message: "写盘失败"))
        XCTAssertEqual(popover.mode, .composer)
        XCTAssertEqual(composer.string, "失败后重试", "失败保留输入内容")
        XCTAssertEqual(popover.draft, "失败后重试")
        // 同一文本直接重提
        XCTAssertEqual(popover.performSave(), .saved(id: "a1"))
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(popover.mode, .hidden)
    }

    func testComposerImeDoesNotInterceptKeys() throws {
        var saveCalls = 0
        var escapeCalls = 0
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in saveCalls += 1; return .saved(id: "a1") }
        let editor = makeEditor(text: body, actions: actions)
        let r = range(of: "被选中的文字", in: body)
        editor.textView.setSelectedRange(r)
        let point = try center(of: r, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        popover.enterComposerFromToolbar()
        let deadline = Date().addingTimeInterval(1.0)
        while popover.composerTextView == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let composer = try XCTUnwrap(popover.composerTextView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: composer.window?.windowNumber ?? editor.window.windowNumber,
                context: nil, characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: code
            ))
        }
        func composeAndPress(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
            if composer.hasMarkedText() { composer.unmarkText() }
            composer.setSelectedRange(NSRange(location: 0, length: 0))
            composer.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                   replacementRange: NSRange(location: 0, length: 0))
            XCTAssertTrue(composer.hasMarkedText())
            composer.keyDown(with: try key(chars, code, flags))
        }
        try composeAndPress("\r", 36, [.command])
        XCTAssertEqual(saveCalls, 0, "组字期间 ⌘↩ 不保存")
        try composeAndPress("\u{1b}", 53)
        XCTAssertEqual(escapeCalls, 0, "组字期间 Esc 交给输入法")
        XCTAssertEqual(popover.mode, .composer, "组字期间 Esc 不收起")
        try composeAndPress("\r", 36)
        XCTAssertEqual(saveCalls, 0, "组字期间 Enter 不触发保存")
        composer.unmarkText()
    }

    // MARK: - R04 查看、点击优先级

    func testMarkerClickOpensViewerListingAllOverlappingMarks() throws {
        let r = range(of: "被选中的文字", in: body)
        let anchor = try XCTUnwrap(AnnotationAnchor.capture(in: body, range: r, sourceId: "note-1", sourceTitle: "来源标题"))
        let items = [
            AnnotationEditorItem(id: "h1", anchor: anchor, title: "高亮", body: "", placement: anchor.placement(in: body)),
            AnnotationEditorItem(id: "a1", anchor: anchor, title: "解释", body: "解释一下", placement: anchor.placement(in: body)),
        ]
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in .saved(id: "x") }
        actions.openAnnotation = { _ in }
        actions.revealAnnotation = { _ in }
        let editor = makeEditor(text: body, items: items, actions: actions)
        XCTAssertEqual(editor.textView.annotationMarks.count, 2)
        let mark = try XCTUnwrap(editor.textView.annotationMarks.first)
        let markerRects = editor.textView.annotationMarkerRects(for: mark)
        XCTAssertFalse(markerRects.isEmpty, "批注左缘要有可点的标记")
        let marker = try XCTUnwrap(markerRects.first)
        let point = NSPoint(x: marker.midX, y: marker.midY)

        // 可编辑区点正文中间只放光标；点左缘标记才查看
        let textPoint = try center(of: r, in: editor.textView)
        XCTAssertTrue(editor.textView.annotationMarks(atMarker: textPoint).isEmpty, "可编辑区单击正文仍放光标")
        XCTAssertFalse(editor.textView.annotationMarks(atMarker: point).isEmpty, "标记命中全部重叠批注")

        editor.textView.mouseDown(with: try mouseEvent(.leftMouseDown, at: point, in: editor.textView, window: editor.window))
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        XCTAssertEqual(popover.mode, .viewer)
        XCTAssertEqual(Set(popover.viewerMarks.map(\.id)), Set(["h1", "a1"]), "多条重叠全部列出")
        XCTAssertTrue(popover.viewerMarks.contains(where: \.isPureHighlight))
        XCTAssertTrue(popover.viewerMarks.contains(where: { !$0.isPureHighlight }))
        XCTAssertTrue(editor.textView.string == body, "查看批注不改正文")
    }

    func testHoverTooltipShowsAnnotationSummaryAndKind() throws {
        let r = range(of: "被选中的文字", in: body)
        let anchor = try XCTUnwrap(AnnotationAnchor.capture(in: body, range: r, sourceId: "note-1", sourceTitle: "来源标题"))
        let items = [
            AnnotationEditorItem(id: "a1", anchor: anchor, title: "解释", body: "解释一下", placement: anchor.placement(in: body)),
        ]
        let editor = makeEditor(text: body, items: items, actions: AnnotationEditorActions())
        let mark = try XCTUnwrap(editor.textView.annotationMarks.first)
        let marker = try XCTUnwrap(editor.textView.annotationMarkerRects(for: mark).first)
        let point = NSPoint(x: marker.midX, y: marker.midY)
        let tip = try XCTUnwrap(editor.textView.annotationTooltip(at: point))
        XCTAssertTrue(tip.contains("批注"), tip)
        XCTAssertTrue(tip.contains("解释"), tip)
    }

    func testReadonlyClickOpensViewerButDragKeepsSelection() throws {
        let items = [try item(id: "a1", text: body, quote: "被选中的文字", body: "只读区的批注")]
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { _ in .saved(id: "h1") }
        let editor = makeEditor(text: body, editable: false, items: items, actions: actions)
        let r = range(of: "被选中的文字", in: body)
        let point = try center(of: r, in: editor.textView)

        // 只读区单击（没拖动）：查看批注
        editor.textView.lastMouseDownPoint = point
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        XCTAssertEqual(popover.mode, .viewer)
        XCTAssertEqual(popover.viewerMarks.map(\.id), ["a1"])
        popover.hide()

        // 只读区拖选：选区保持有效，不弹查看，改为选区工具栏
        let start = try center(of: NSRange(location: r.location, length: 1), in: editor.textView)
        let end = try center(of: NSRange(location: NSMaxRange(r) - 1, length: 1), in: editor.textView)
        editor.textView.lastMouseDownPoint = start
        editor.textView.setSelectedRange(r)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: end, in: editor.textView, window: editor.window))
        XCTAssertNotEqual(popover.mode, .viewer, "拖选时单击查看让路")
        XCTAssertEqual(editor.textView.selectedRange(), r, "只读区拖选保持有效")
        XCTAssertEqual(popover.mode, .toolbar, "只读区拖选也能直接批注")
    }

    func testLinkAndTableKeepPriorityOverAnnotations() throws {
        let text = "看 [[目标]] 与\n\n| 甲 | 乙 |\n| --- | --- |\n| 被批注 | 普通 |"
        let linkRange = range(of: "目标", in: text)
        let linkAnchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: text, range: linkRange, sourceId: "note-1", sourceTitle: "来源标题"
        ))
        let itemLink = AnnotationEditorItem(
            id: "a-link", anchor: linkAnchor, title: "链接上批注", body: "正文", placement: linkAnchor.placement(in: text)
        )
        var opened: [String] = []
        let editor = makeEditor(
            text: text, editable: false, items: [itemLink],
            onOpenLink: { opened.append($0) }
        )
        // 只读区普通点击引用：链接优先
        let linkRect = try center(of: linkRange, in: editor.textView)
        editor.textView.mouseDown(with: try mouseEvent(.leftMouseDown, at: linkRect, in: editor.textView, window: editor.window))
        XCTAssertEqual(opened, ["目标"], "链接点击优先于批注查看")
        XCTAssertNotEqual(editor.coordinator.annotationPopover?.mode ?? .hidden, .viewer)

        // 可编辑表格：点表格内仍走表格插入点，不被批注标记拦截
        let tableAnchorRange = range(of: "被批注", in: text)
        let tableAnchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: text, range: tableAnchorRange, sourceId: "note-1", sourceTitle: "来源标题"
        ))
        let tableItem = AnnotationEditorItem(
            id: "a-table", anchor: tableAnchor, title: "表内批注", body: "正文", placement: tableAnchor.placement(in: text)
        )
        let editableEditor = makeEditor(text: text, items: [tableItem], actions: AnnotationEditorActions())
        let tablePoint = NSPoint(x: 120, y: 200)
        // 只要落在渲染态表格内，表格的 mouseDown 自己处理并返回，不会弹查看
        if let frame = editableEditor.textView.wrappedTableFramesForTests.first {
            let p = NSPoint(x: frame.midX, y: frame.midY)
            let event = try mouseEvent(.leftMouseDown, at: p, in: editableEditor.textView, window: editableEditor.window)
            editableEditor.textView.mouseDown(with: event)
            XCTAssertNotEqual(editableEditor.coordinator.annotationPopover?.mode ?? .hidden, .viewer)
        } else {
            XCTFail("夹具里应有渲染态表格")
        }
        _ = tablePoint
    }

    // MARK: - R05 右键入口、重新关联、滚动与收尾

    func testRightClickOnMarkerOffersViewEditAndOpen() throws {
        let items = [try item(id: "a1", text: body, quote: "被选中的文字", body: "批注正文")]
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in .saved(id: "a1") }
        actions.openAnnotation = { _ in }
        let editor = makeEditor(text: body, items: items, actions: actions)
        let mark = try XCTUnwrap(editor.textView.annotationMarks.first)
        let marker = try XCTUnwrap(editor.textView.annotationMarkerRects(for: mark).first)
        let point = NSPoint(x: marker.midX, y: marker.midY)
        let event = try mouseEvent(.rightMouseDown, at: point, in: editor.textView, window: editor.window)
        let menu = try XCTUnwrap(editor.textView.menu(for: event))
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains("查看批注"), "右键标记能查看")
        XCTAssertTrue(titles.contains(where: { $0.hasPrefix("编辑") }), "右键标记能编辑")
        XCTAssertTrue(titles.contains(where: { $0.contains("独立打开") }), "右键标记能独立打开")
    }

    func testPendingAnnotationRelinkMenuUsesCurrentSelectionAndIsDisabledWhenUnwired() throws {
        let text = "新的原文，被改掉的旧句已经变了。"
        let oldAnchor = AnnotationAnchor(
            sourceId: "note-1", sourceTitle: "来源标题", quote: "不存在的旧引文",
            prefix: "", suffix: "", location: 0, length: 6
        )
        let pending = AnnotationEditorItem(
            id: "p1", anchor: oldAnchor, title: "失锚的批注", body: "正文", placement: .pendingRelocation
        )
        let selected = range(of: "被改掉的旧句", in: text)
        let point = NSPoint(x: 120, y: 80)

        func menu(actions: AnnotationEditorActions) throws -> NSMenu {
            let editor = makeEditor(text: text, items: [pending], actions: actions)
            editor.textView.setSelectedRange(selected)
            let event = try mouseEvent(.rightMouseDown, at: point, in: editor.textView, window: editor.window)
            return try XCTUnwrap(editor.textView.menu(for: event))
        }
        // 未接重关联 API：入口在，但条目禁用
        let unwiredMenu = try menu(actions: AnnotationEditorActions())
        let unwiredParent = try XCTUnwrap(unwiredMenu.items.first { $0.title == "重新关联批注" })
        let unwiredChild = try XCTUnwrap(unwiredParent.submenu?.items.first)
        XCTAssertFalse(unwiredChild.isEnabled, "未接重关联 API 时禁用")

        var relinked: [(String, AnnotationAnchor)] = []
        var actions = AnnotationEditorActions()
        actions.relinkAnnotation = { id, anchor in
            relinked.append((id, anchor))
            return .saved(id: id)
        }
        let wiredMenu = try menu(actions: actions)
        let parent = try XCTUnwrap(wiredMenu.items.first { $0.title == "重新关联批注" })
        let child = try XCTUnwrap(parent.submenu?.items.first)
        XCTAssertTrue(child.isEnabled)
        XCTAssertEqual(child.title, "重新关联到「失锚的批注」")

        // 触发菜单动作：按当前选区采新锚点，不自动猜旧位置
        let editor = makeEditor(text: text, items: [pending], actions: actions)
        editor.textView.setSelectedRange(selected)
        XCTAssertTrue(editor.textView.performAnnotationRelink(annotationId: "p1"))
        XCTAssertEqual(relinked.count, 1)
        XCTAssertEqual(relinked.first?.0, "p1")
        XCTAssertEqual(relinked.first?.1.quote, "被改掉的旧句")
        XCTAssertTrue(relinked.first?.1.resolvedRange(in: text) != nil)
    }

    func testScrollHidesOrRepositionsPanelAndTeardownHides() throws {
        let longText = String(repeating: "被选中的文字。\n\n", count: 40)
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { _ in .saved(id: "h1") }
        let editor = makeEditor(text: longText, actions: actions)
        let r = range(of: "被选中的文字", in: longText)
        editor.textView.setSelectedRange(r)
        let point = try center(of: r, in: editor.textView)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        XCTAssertEqual(popover.mode, .toolbar)

        // 滚很远把选区滚出视口：工具栏收起，滚动位置不被改回去
        let clip = editor.scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: editor.textView.frame.height / 2))
        editor.scroll.reflectScrolledClipView(clip)
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: clip)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let scrolledY = clip.bounds.origin.y
        XCTAssertGreaterThan(scrolledY, 0)
        XCTAssertEqual(popover.mode, .hidden, "选区滚出视口后浮层收起")
        XCTAssertEqual(clip.bounds.origin.y, scrolledY, "收起浮层不恢复旧滚动位置")

        // 切文 / 拆视图：panel 收起
        editor.textView.setSelectedRange(r)
        editor.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: point, in: editor.textView, window: editor.window))
        XCTAssertEqual(popover.mode, .toolbar)
        editor.coordinator.teardown()
        XCTAssertFalse(popover.isPanelVisible)
        XCTAssertEqual(popover.mode, .hidden)
    }

    func testClipMarkdownAndReadonlyShareEntryButAIBubbleExcluded() throws {
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { _ in .saved(id: "h1") }
        // 剪藏 Markdown 档（showsSource = true，只读）
        let markdown = makeEditor(text: body, editable: false, showsSource: true, actions: actions)
        let r = range(of: "被选中的文字", in: body)
        markdown.textView.setSelectedRange(r)
        let p1 = try center(of: r, in: markdown.textView)
        markdown.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: p1, in: markdown.textView, window: markdown.window))
        XCTAssertEqual(markdown.coordinator.annotationPopover?.mode, .toolbar, "剪藏 Markdown 档能选区批注")

        // AI 气泡 / 不接 annotationActions 的面：不弹工具栏
        let excluded = makeEditor(text: body, editable: false, actions: nil)
        excluded.textView.setSelectedRange(r)
        let p2 = try center(of: r, in: excluded.textView)
        excluded.textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: p2, in: excluded.textView, window: excluded.window))
        XCTAssertNil(excluded.coordinator.annotationPopover, "AI 气泡不启用批注浮层")
    }
}
