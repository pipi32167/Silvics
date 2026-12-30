import AppKit
import SwiftUI
import XCTest
@testable import Silvics

/// issue #122：长笔记滚动后保存高亮不该跳页，也不该把高亮画到错误位置。
///
/// 用例走真实 `NoteEditorView` / `EditorTextView` / `NSScrollView` / `AppState`
/// 与 `AnnotationEditorBridge`：在长文里滚到非零位置、选中可见文字、走工具栏同一条
/// `highlightSelection` 保存，再对滚动偏移、选区、撤销栈、整篇重排/改窗宽与
/// bitmap 里的高亮像素对账。
@MainActor
private struct Issue122Host: View {
    @ObservedObject var app: AppState
    let noteId: String

    var body: some View {
        if let note = app.current, note.id == noteId {
            // 固定用默认外观：不读真实 UserDefaults 里的字体族，避免 App 启动后字体检查
            // 完成时把测试中的排版换掉（行高/折行变化会让像素与几何断言飘）。
            NoteEditorView(
                initialText: note.body,
                text: note.body,
                textRevision: app.bodyRevision,
                liveText: { app.current?.body ?? note.body },
                resolvedKeys: app.resolvedKeys,
                taskTable: app.taskRowTable,
                mentions: app.mentionDecorations(),
                annotationAnchors: app.annotationAnchors(forSource: note.id),
                annotationItems: AnnotationEditorBridge.items(app: app, sourceId: note.id),
                annotationSourceId: note.id,
                annotationSourceTitle: note.title,
                annotationActions: AnnotationEditorBridge.actions(app: app),
                appearance: AppearanceSettings(),
                vaultURL: app.vaultURL,
                onChange: { app.bodyDidChange($0) },
                completionProvider: { query, limit in app.completionItems(query: query, limit: limit) },
                onOpenLink: { app.openTitle($0) }
            )
        } else {
            EmptyView()
        }
    }
}

@MainActor
final class Issue122AnnotationScrollTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!
    private var savedTheme: AppearanceSettings!

    /// 超过一屏很多的长文；第 80 个段落会在列宽下折成两行，对应截图里一长一短两块高亮。
    private let highlightParagraph =
        "第八十行这是用于测试长文滚动后选中可见文字并高亮的第一段很长文字，它会在当前列宽下自动换成两行显示，方便验证高亮底色。"

    override func setUpWithError() throws {
        savedTheme = Theme.appearance
        vault = TempVault("issue122")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        app = AppState(repo: repo)
        Theme.apply(AppearanceSettings())
    }

    override func tearDown() {
        Theme.apply(savedTheme)
        app = nil
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 夹具

    private func pump(_ seconds: TimeInterval = 0.15) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func makeLongBody() -> String {
        var paragraphs: [String] = []
        for index in 1...120 {
            if index == 80 {
                paragraphs.append(highlightParagraph)
            } else {
                paragraphs.append("第\(index)行：这是一段用来撑长笔记正文的普通文字，方便滚动到中段和底部进行验证。")
            }
        }
        return paragraphs.joined(separator: "\n\n")
    }

    private func makeSource() throws -> Note {
        var note = Note.draft(title: "长文高亮滚动")
        note.body = makeLongBody()
        return try repo.save(note)
    }

    private func findEditor(in view: NSView) -> EditorTextView? {
        if let editor = view as? EditorTextView { return editor }
        for sub in view.subviews {
            if let found = findEditor(in: sub) { return found }
        }
        return nil
    }

    private func findScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.documentView is EditorTextView { return scroll }
        for sub in view.subviews {
            if let found = findScroll(in: sub) { return found }
        }
        return nil
    }

    /// 屏幕外、不抢焦点的独立窗口里挂真实编辑器。
    private func hostEditor(
        note: Note,
        width: CGFloat = 640,
        height: CGFloat = 480
    ) throws -> (window: NSWindow, textView: EditorTextView, scroll: NSScrollView) {
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: width, height: height),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: Issue122Host(app: app, noteId: note.id))
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.contentView = hosting
        window.orderFront(nil)
        addTeardownBlock { window.orderOut(nil) }
        pump(0.4)
        hosting.layoutSubtreeIfNeeded()
        let textView = try XCTUnwrap(findEditor(in: hosting), "找不到编辑器")
        let scroll = try XCTUnwrap(findScroll(in: hosting), "找不到滚动视图")
        // 测试窗口不挂滚动条：系统自动隐藏/显示滚动条会改 clip 宽度、让长文整篇重排，
        // 列宽必须在整条用例里稳定（正文列宽、选区和像素对账都按它算）。
        scroll.hasVerticalScroller = false
        pump(0.2)
        scroll.layoutSubtreeIfNeeded()
        pump(0.15)
        return (window, textView, scroll)
    }

    private func clipScroll(_ scroll: NSScrollView, to y: CGFloat) {
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(clip)
    }

    /// 让 TextKit 2 把长文真正排完，并把 `range` 附近滚进视口。
    private func settle(textView: EditorTextView, scroll: NSScrollView, focus range: NSRange) throws {
        if let manager = textView.textLayoutManager {
            manager.ensureLayout(for: manager.documentRange)
        }
        pump(0.2)
        scroll.layoutSubtreeIfNeeded()
        pump(0.1)
        for _ in 0..<5 {
            let rect = try XCTUnwrap(textView.annotationSelectionRect(for: range))
            let clip = scroll.contentView
            let maxY = max(0, textView.frame.height - clip.bounds.height)
            let target = max(0, min(rect.midY - clip.bounds.height / 2, maxY))
            if abs(clip.bounds.origin.y - target) < 1 { break }
            clipScroll(scroll, to: target)
            pump(0.15)
        }
        let rect = try XCTUnwrap(textView.annotationSelectionRect(for: range))
        XCTAssertTrue(rect.intersects(textView.visibleRect), "夹具：选区要真的在可见范围内")
    }

    private func mouseUp(at point: NSPoint, in textView: EditorTextView, window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: textView.convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        textView.mouseUp(with: event)
    }

    private func selectVisibleParagraph(
        in textView: EditorTextView,
        window: NSWindow,
        range: NSRange
    ) throws -> NSRect {
        let rect = try XCTUnwrap(textView.annotationSelectionRect(for: range))
        textView.setSelectedRange(range)
        try mouseUp(at: NSPoint(x: rect.midX, y: rect.midY), in: textView, window: window)
        pump(0.05)
        return rect
    }

    // MARK: - 渲染对账

    private func renderBitmap(of view: NSView) -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private struct HighlightPixels {
        var count = 0
        var bounds: NSRect?
        var outsideCount = 0
    }

    /// 在真实绘制结果里找出高亮底色像素（按主题色 + 绿色偏移过滤掉灰/白/文字抗锯齿），
    /// 返回像素数、包围盒（`view` 坐标）以及落到期望矩形之外的数量。
    private func highlightPixels(
        in rep: NSBitmapImageRep,
        view: NSView,
        expected: NSRect
    ) -> HighlightPixels {
        let target = Tokens.annotationHighlightColor(Tokens.theme.palette, dark: Tokens.isDark)
            .usingColorSpace(.sRGB)!
        let tr = target.redComponent, tg = target.greenComponent, tb = target.blueComponent
        let scaleX = view.bounds.width > 0 ? CGFloat(rep.pixelsWide) / view.bounds.width : 1
        let scaleY = view.bounds.height > 0 ? CGFloat(rep.pixelsHigh) / view.bounds.height : 1
        let allowed = expected.insetBy(dx: -4, dy: -4)
        // 每 1 pt 采一个点即可对账；整幅逐像素在 2x 屏上太慢。
        let stepX = max(1, Int(scaleX.rounded()))
        let stepY = max(1, Int(scaleY.rounded()))
        var result = HighlightPixels()
        for y in stride(from: 0, to: rep.pixelsHigh, by: stepY) {
            for x in stride(from: 0, to: rep.pixelsWide, by: stepX) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                guard abs(c.redComponent - tr) <= 0.04,
                      abs(c.greenComponent - tg) <= 0.04,
                      abs(c.blueComponent - tb) <= 0.04,
                      c.greenComponent - c.redComponent >= 0.012,
                      c.greenComponent - c.blueComponent >= 0.015 else { continue }
                let vx = (CGFloat(x) + 0.5) / scaleX
                let rawY = (CGFloat(y) + 0.5) / scaleY
                let vy = view.isFlipped ? rawY : view.bounds.height - rawY
                let point = NSPoint(x: vx, y: vy)
                result.count += 1
                if let b = result.bounds {
                    result.bounds = b.union(NSRect(origin: point, size: .zero))
                } else {
                    result.bounds = NSRect(origin: point, size: .zero)
                }
                if !allowed.contains(point) { result.outsideCount += 1 }
            }
        }
        return result
    }

    private func expectedLocalRect(
        for range: NSRange,
        textView: EditorTextView,
        scroll: NSScrollView
    ) -> NSRect {
        let docRect = textView.annotationSelectionRect(for: range) ?? .zero
        return scroll.convert(docRect, from: textView)
    }

    private func assertHighlightRendered(
        _ rep: NSBitmapImageRep,
        scroll: NSScrollView,
        expected: NSRect,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let stats = highlightPixels(in: rep, view: scroll, expected: expected)
        XCTAssertGreaterThan(stats.count, 100, "应在选中的两行文字后画出高亮底色", file: file, line: line)
        XCTAssertEqual(stats.outsideCount, 0, "高亮不应出现在选区之外（残影/坐标错位）", file: file, line: line)
        if let bounds = stats.bounds {
            XCTAssertEqual(bounds.minX, expected.minX, accuracy: 5, "高亮左缘对齐选区", file: file, line: line)
            XCTAssertEqual(bounds.maxX, expected.maxX, accuracy: 5, "高亮右缘对齐选区", file: file, line: line)
            XCTAssertEqual(bounds.minY, expected.minY, accuracy: 5, "高亮上缘对齐选区", file: file, line: line)
            XCTAssertEqual(bounds.maxY, expected.maxY, accuracy: 5, "高亮下缘对齐选区", file: file, line: line)
        }
    }

    // MARK: - 症状 1：保存高亮跳页 / 选区 / 撤销栈

    func testSavingHighlightInScrolledLongNoteKeepsScrollSelectionAndUndo() throws {
        let note = try makeSource()
        app.loadAll()
        app.select(note.id)
        let hosted = try hostEditor(note: note)
        let textView = hosted.textView
        let scroll = hosted.scroll
        let clip = scroll.contentView

        // 先留一步可撤销的键入，验证保存高亮不破坏撤销栈。
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.insertText("编", replacementRange: NSRange(location: 0, length: 0))
        pump(0.2)
        let editedText = textView.string
        XCTAssertTrue(editedText.hasPrefix("编"), "夹具：键入应进入正文")
        let range = (editedText as NSString).range(of: highlightParagraph)
        XCTAssertNotEqual(range.location, NSNotFound, "夹具：找到长文里的目标段落")
        try settle(textView: textView, scroll: scroll, focus: range)

        let scrollBefore = clip.bounds.origin
        XCTAssertGreaterThan(scrollBefore.y, 1000, "夹具：滚到长文中段（非零偏移）")
        let rectBefore = try selectVisibleParagraph(in: textView, window: hosted.window, range: range)
        XCTAssertEqual(textView.selectedRange(), range)
        XCTAssertEqual(textView.annotationMarks.count, 0)

        // 与鼠标点选区工具栏「高亮」同一条保存链路。
        textView.highlightSelection(nil)
        pump(0.4)

        XCTAssertEqual(try repo.annotations().count, 1, "高亮落库一条纯高亮")
        XCTAssertEqual(try repo.annotations().first?.body, "", "纯高亮正文为空")
        let marks = textView.annotationMarks
        XCTAssertEqual(marks.count, 1, "保存后编辑器立即拿到高亮 mark")
        let mark = try XCTUnwrap(marks.first)
        XCTAssertEqual(mark.range, range)
        XCTAssertTrue(mark.isPureHighlight)
        XCTAssertEqual(clip.bounds.origin, scrollBefore, "保存高亮不能改变阅读滚动位置")
        XCTAssertEqual(textView.selectedRange(), range, "保存高亮不能破坏选区")
        let rectAfter = try XCTUnwrap(textView.annotationSelectionRect(for: mark.range))
        XCTAssertEqual(rectAfter.minY, rectBefore.minY, accuracy: 1, "高亮行几何不变")
        XCTAssertEqual(rectAfter.height, rectBefore.height, accuracy: 1)
        XCTAssertTrue(rectAfter.intersects(textView.visibleRect), "高亮仍在可见范围内")

        // 保存高亮没动撤销栈：一次撤销退回到键入前的原文。
        textView.undo(nil)
        pump(0.2)
        XCTAssertEqual(textView.string, makeLongBody(), "保存高亮后 ⌘Z 仍应撤回此前的键入")
    }

    // MARK: - 症状 2：滚动后高亮绘制位置 / 残影

    func testHighlightRenderingAlignsWithSelectedLinesAfterSaveAndScroll() throws {
        let note = try makeSource()
        app.loadAll()
        app.select(note.id)
        let hosted = try hostEditor(note: note)
        let textView = hosted.textView
        let scroll = hosted.scroll
        let clip = scroll.contentView

        let body = textView.string
        let range = (body as NSString).range(of: highlightParagraph)
        XCTAssertNotEqual(range.location, NSNotFound)
        try settle(textView: textView, scroll: scroll, focus: range)
        // 选在视口偏下处（用户报的场景），并确认它折出两行、两块高亮。
        clipScroll(scroll, to: max(0, clip.bounds.origin.y - 110))
        pump(0.15)
        let sels = try selectVisibleParagraph(in: textView, window: hosted.window, range: range)
        XCTAssertGreaterThan(sels.height, 30, "夹具：选区应折成两行（一长一短两块高亮）")
        let scrollBefore = clip.bounds.origin

        // 保存高亮，等 SwiftUI 把新的 annotationItems 送进同一个编辑器。
        textView.highlightSelection(nil)
        pump(0.4)
        let mark = try XCTUnwrap(textView.annotationMarks.first)
        XCTAssertEqual(mark.range, range)
        XCTAssertEqual(clip.bounds.origin, scrollBefore, "保存高亮不改变滚动位置")
        XCTAssertEqual(textView.selectedRange(), range, "选区仍在")
        // 收起选区底色（真实操作里点别处/继续阅读），这样 bitmap 里只留高亮底色。
        textView.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
        pump(0.15)

        // 1) 保存后原位渲染：高亮像素必须落在两行选区上，别处一点都没有。
        let local0 = expectedLocalRect(for: range, textView: textView, scroll: scroll)
        XCTAssertTrue(scroll.bounds.intersects(local0), "高亮区应在可见范围内")
        let rep0 = renderBitmap(of: scroll)
        assertHighlightRendered(rep0, scroll: scroll, expected: local0)

        // 2) 继续向下滚（目标移到视口上方）：高亮跟着文字走，旧位置无残留。
        clipScroll(scroll, to: min(scrollBefore.y + 220, max(0, textView.frame.height - clip.bounds.height)))
        pump(0.2)
        let local1 = expectedLocalRect(for: range, textView: textView, scroll: scroll)
        let rep1 = renderBitmap(of: scroll)
        assertHighlightRendered(rep1, scroll: scroll, expected: local1)

        // 3) 向上滚回（目标移到视口下方）：仍对齐、无残影。
        clipScroll(scroll, to: max(0, scrollBefore.y - 40))
        pump(0.2)
        let local2 = expectedLocalRect(for: range, textView: textView, scroll: scroll)
        let rep2 = renderBitmap(of: scroll)
        assertHighlightRendered(rep2, scroll: scroll, expected: local2)
    }

    // MARK: - 改窗宽重排：高亮仍落在正文对应行、不跳页

    func testWindowResizeReflowsHighlightWithoutScrollJumpOrGhost() throws {
        let note = try makeSource()
        app.loadAll()
        app.select(note.id)
        let hosted = try hostEditor(note: note)
        let textView = hosted.textView
        let scroll = hosted.scroll
        let clip = scroll.contentView

        let body = textView.string
        let range = (body as NSString).range(of: highlightParagraph)
        try settle(textView: textView, scroll: scroll, focus: range)
        _ = try selectVisibleParagraph(in: textView, window: hosted.window, range: range)
        textView.highlightSelection(nil)
        pump(0.4)
        let mark = try XCTUnwrap(textView.annotationMarks.first)
        textView.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
        pump(0.15)
        let originBefore = clip.bounds.origin
        let rectBefore = try XCTUnwrap(textView.annotationSelectionRect(for: mark.range))

        // 640 → 520 改变正文列宽，触发 TextKit 2 整篇重排。
        hosted.window.contentView?.frame = NSRect(x: 0, y: 0, width: 520, height: 480)
        pump(0.5)
        scroll.layoutSubtreeIfNeeded()

        XCTAssertEqual(clip.bounds.origin.y, originBefore.y, accuracy: 1, "改窗宽重排不改变阅读位置")
        let rectAfter = try XCTUnwrap(textView.annotationSelectionRect(for: mark.range))
        XCTAssertTrue(rectAfter.intersects(textView.visibleRect), "重排后高亮仍应在可见范围内")
        XCTAssertGreaterThan(rectAfter.height, rectBefore.height + 5, "列变窄后两行选区会折成更多行")
        let local = expectedLocalRect(for: mark.range, textView: textView, scroll: scroll)
        XCTAssertTrue(scroll.bounds.intersects(local))
        let rep = renderBitmap(of: scroll)
        assertHighlightRendered(rep, scroll: scroll, expected: local)
    }

    // MARK: - 整篇重排（键入触发）：不跳页、高亮坐标不漂

    func testFullRestyleAfterHighlightKeepsScrollAndHighlightGeometry() throws {
        let note = try makeSource()
        app.loadAll()
        app.select(note.id)
        let hosted = try hostEditor(note: note)
        let textView = hosted.textView
        let scroll = hosted.scroll
        let clip = scroll.contentView

        let body = textView.string
        let range = (body as NSString).range(of: highlightParagraph)
        try settle(textView: textView, scroll: scroll, focus: range)
        _ = try selectVisibleParagraph(in: textView, window: hosted.window, range: range)
        textView.highlightSelection(nil)
        pump(0.4)
        let mark = try XCTUnwrap(textView.annotationMarks.first)
        textView.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
        pump(0.15)
        let originBefore = clip.bounds.origin
        let rectBefore = try XCTUnwrap(textView.annotationSelectionRect(for: mark.range))

        // 在文末下方很远处键入一个字符：真实走 textDidChange → 整篇 restyle。
        let tail = (textView.string as NSString).range(of: "第120行：这是一段用来撑长笔记正文的普通文字")
        XCTAssertNotEqual(tail.location, NSNotFound)
        textView.insertText("补", replacementRange: NSRange(location: NSMaxRange(tail), length: 0))
        pump(0.25)
        XCTAssertTrue(textView.string.contains("补"))

        XCTAssertEqual(clip.bounds.origin.y, originBefore.y, accuracy: 1, "整篇重排不改变阅读位置")
        let rectAfter = try XCTUnwrap(textView.annotationSelectionRect(for: mark.range))
        XCTAssertEqual(rectAfter.minY, rectBefore.minY, accuracy: 1, "高亮仍在同一行起点")
        XCTAssertEqual(rectAfter.height, rectBefore.height, accuracy: 1)
        XCTAssertTrue(rectAfter.intersects(textView.visibleRect))
        let local = expectedLocalRect(for: mark.range, textView: textView, scroll: scroll)
        let rep = renderBitmap(of: scroll)
        assertHighlightRendered(rep, scroll: scroll, expected: local)
    }
}
