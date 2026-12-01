import AppKit
import XCTest
@testable import Silvics

/// issue #60 间距：代码块外侧间距（R1）、容器里的围栏（R2）、引用段落样式压倒代码与标题（R3）。
///
/// 断言全部落在**实际排版量**上（text segment frame、自绘底色矩形、段落参数），不靠目测：
/// 底色矩形与自绘共用 `EditorTextView.codeBlockBackgroundBoxes()`，行位置取自 `TextLayoutManager`
/// 的 segment frame。数值口径与验收报告里的表格一致。
final class Issue60SpacingTests: XCTestCase {

    // MARK: - 工具

    @MainActor
    private func makeEditor(
        _ text: String,
        width: CGFloat = 520,
        caret: Int? = nil,
        appearance: AppearanceSettings = AppearanceSettings(),
        compact: Bool = false
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 400)
        textView.textContainer?.widthTracksTextView = true
        textView.baseTextInset = compact
            ? NSSize(width: ListLayout.gutter, height: 1)
            : NSSize(width: 28, height: 24)
        textView.textContainerInset = textView.baseTextInset
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: appearance,
            editable: !compact,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onCreateNote: { _ in nil },
            onOpenLink: { _ in },
            compact: compact
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(max(0, caret ?? length), length), length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 某个区间在文本容器坐标（不含 `textContainerOrigin`）里的纵向范围。
    @MainActor
    private func extent(of range: NSRange, in textView: EditorTextView) -> (top: CGFloat, bottom: CGFloat)? {
        guard let manager = textView.textLayoutManager, let storage = textView.textStorage,
              range.length > 0, range.location + range.length <= storage.length else { return nil }
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: textRange)
        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            top = min(top, frame.minY)
            bottom = max(bottom, frame.maxY)
            return true
        }
        guard bottom > top else { return nil }
        return (top, bottom)
    }

    /// 某一行（按 UTF-16 偏移定位）的纵向范围。
    @MainActor
    private func extentOfLine(at index: Int, in textView: EditorTextView) -> (top: CGFloat, bottom: CGFloat)? {
        let ns = textView.string as NSString
        guard ns.length > 0 else { return nil }
        let paragraph = ns.paragraphRange(for: NSRange(location: min(max(0, index), ns.length - 1), length: 0))
        return extent(of: paragraph, in: textView)
    }

    /// 自绘底色矩形（去掉 `textContainerOrigin`，与上面的行范围同一坐标系）。
    @MainActor
    private func boxes(in textView: EditorTextView) -> [NSRect] {
        let origin = textView.textContainerOrigin.y
        return textView.codeBlockBackgroundBoxes().map {
            NSRect(x: $0.minX, y: $0.minY - origin, width: $0.width, height: $0.height)
        }
    }

    @MainActor
    private func paragraphStyle(at index: Int, in textView: EditorTextView) -> NSParagraphStyle? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return storage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
    }

    @MainActor
    private func font(at index: Int, in textView: EditorTextView) -> NSFont? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont
    }

    @MainActor
    private func color(at index: Int, in textView: EditorTextView) -> NSColor? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
    }

    private func sameColor(_ lhs: NSColor?, _ rhs: NSColor?) -> Bool {
        guard let lhs, let rhs else { return false }
        guard let a = lhs.usingColorSpace(.sRGB), let b = rhs.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.004
            && abs(a.greenComponent - b.greenComponent) < 0.004
            && abs(a.blueComponent - b.blueComponent) < 0.004
            && abs(a.alphaComponent - b.alphaComponent) < 0.004
    }

    private func offset(of needle: String, in text: String) -> Int {
        (text as NSString).range(of: needle).location
    }

    /// 一段文字上方 / 下方最近一行到它的距离（用作「底色与相邻文字之间留了多少」）。
    @MainActor
    private func gapAbove(box: NSRect, in textView: EditorTextView, text: String) -> CGFloat? {
        let ns = textView.string as NSString
        var best: CGFloat?
        var index = 0
        while index < ns.length {
            let line = ns.lineRange(for: NSRange(location: index, length: 0))
            index = line.location + line.length
            guard let ext = extent(of: line, in: textView), ext.bottom <= box.minY + 0.01 else { continue }
            best = best.map { min($0, box.minY - ext.bottom) } ?? box.minY - ext.bottom
        }
        return best
    }

    @MainActor
    private func gapBelow(box: NSRect, in textView: EditorTextView, text: String) -> CGFloat? {
        let ns = textView.string as NSString
        var best: CGFloat?
        var index = 0
        while index < ns.length {
            let line = ns.lineRange(for: NSRange(location: index, length: 0))
            index = line.location + line.length
            guard let ext = extent(of: line, in: textView), ext.top >= box.maxY - 0.01 else { continue }
            best = best.map { min($0, ext.top - box.maxY) } ?? ext.top - box.maxY
        }
        return best
    }

    /// 文本里第 `n` 条围栏（``` 或 ```swift）的起点，从 0 开始数。
    private func fenceOffset(_ n: Int, in text: String) -> Int {
        let ns = text as NSString
        var search = NSRange(location: 0, length: ns.length)
        var found: [Int] = []
        while search.length > 0 {
            let hit = ns.range(of: "```", options: [], range: search)
            guard hit.location != NSNotFound else { break }
            found.append(hit.location)
            let next = hit.location + hit.length
            search = NSRange(location: next, length: ns.length - next)
        }
        return found[min(n, found.count - 1)]
    }

    // MARK: - R1 代码块外侧间距

    /// 两块紧挨着写（中间不空行）：底色不许叠在一起，至少留 2 pt。
    @MainActor
    func testAdjacentCodeBlocksStayClear() {
        let text = "首段\n\n```swift\nlet a = 1\n```\n```swift\nlet b = 2\n```\n\n尾段"
        let (textView, _, _) = makeEditor(text, caret: 1)
        let rects = boxes(in: textView)
        XCTAssertEqual(rects.count, 2)
        XCTAssertFalse(rects[0].intersects(rects[1]), "相邻两块的底色不许相交：\(rects)")
        let clear = rects[1].minY - rects[0].maxY
        // 间距不是靠常量硬塞出来的：上块的收尾围栏带 `paragraphSpacing`、下块的开头围栏带
        // `paragraphSpacingBefore`，两份段距相加才撑出这条缝。先钉住这两份输入，
        // 免得以后改写入顺序（`applyBlocks` → `applyCodeLineSpacing` → `applyFenceLines`）时被覆盖成 0。
        let close1 = paragraphStyle(at: fenceOffset(1, in: text), in: textView)
        let open2 = paragraphStyle(at: fenceOffset(2, in: text), in: textView)
        XCTAssertEqual(
            close1?.paragraphSpacing ?? -1, Theme.codeBlockSpacingAfter, accuracy: 0.01,
            "上块收尾围栏的段后距（实测 \(String(describing: close1?.paragraphSpacing))）"
        )
        XCTAssertEqual(
            open2?.paragraphSpacingBefore ?? -1, Theme.codeBlockSpacingBefore, accuracy: 0.01,
            "下块开头围栏的段前距（实测 \(String(describing: open2?.paragraphSpacingBefore))）"
        )
        XCTAssertGreaterThanOrEqual(clear, 2, "相邻两块至少留 2 pt：实测 \(clear)")
        XCTAssertLessThan(clear, 20, "相邻两块不该被推开一整段：实测 \(clear)")
    }

    /// 六块紧挨着（中间不空行）：每一对都要留 2 pt，且底色高度一致（没有哪一块被挤扁）。
    ///
    /// 三连以上最容易漏的是「只有首块 / 只有末块」的分支：中间那几对的围栏如果拿不到段距，
    /// 底色就会一对一对地叠起来。
    @MainActor
    func testSixCodeBlocksEachKeepClearGaps() {
        let blocks = (0..<6).map { "\n```swift\nlet v\($0) = \($0)\n```" }.joined()
        let text = "首段" + blocks
        let (textView, _, _) = makeEditor(text, caret: 1)
        let rects = boxes(in: textView)
        XCTAssertEqual(rects.count, 6)
        for index in 1..<rects.count {
            let clear = rects[index].minY - rects[index - 1].maxY
            XCTAssertGreaterThanOrEqual(clear, 2, "第 \(index - 1) / \(index) 块之间：实测 \(clear)")
            // 三连、六连时「只有首块 / 只有末块」这类分支最容易漏：每一对的围栏都要拿到段距。
            let close = paragraphStyle(at: fenceOffset(index * 2 - 1, in: text), in: textView)
            let open = paragraphStyle(at: fenceOffset(index * 2, in: text), in: textView)
            XCTAssertEqual(close?.paragraphSpacing ?? -1, Theme.codeBlockSpacingAfter, accuracy: 0.01,
                           "第 \(index - 1) 块收尾围栏段后距")
            XCTAssertEqual(open?.paragraphSpacingBefore ?? -1, Theme.codeBlockSpacingBefore, accuracy: 0.01,
                           "第 \(index) 块开头围栏段前距")
        }
        let heights = Set(rects.map { Int($0.height.rounded()) })
        XCTAssertEqual(heights.count, 1, "六块底色高度一致：\(heights)")
    }

    /// 块与上下段落之间留 8–10 pt（紧挨着写、不空行）。
    @MainActor
    func testCodeBlockKeepsGapToSurroundingParagraphs() throws {
        let text = "段前文字\n```swift\nlet a = 1\n```\n段后文字"
        let (textView, _, _) = makeEditor(text, caret: 1)
        let box = try XCTUnwrap(boxes(in: textView).first)
        let above = try XCTUnwrap(gapAbove(box: box, in: textView, text: text))
        let below = try XCTUnwrap(gapBelow(box: box, in: textView, text: text))
        XCTAssertGreaterThanOrEqual(above, 8, "块上方与上文至少 8 pt：实测 \(above)")
        XCTAssertLessThanOrEqual(above, 12, "块上方不该超过 12 pt：实测 \(above)")
        XCTAssertGreaterThanOrEqual(below, 8, "块下方与下文至少 8 pt：实测 \(below)")
        XCTAssertLessThanOrEqual(below, 12, "块下方不该超过 12 pt：实测 \(below)")
    }

    /// 标题后紧跟代码块：至少 6 pt（修前是 2 pt，围栏行折殁把段前距吞掉了）。
    @MainActor
    func testCodeBlockAfterHeadingKeepsGap() throws {
        let text = "## 标题\n```swift\nlet a = 1\n```\n尾段"
        let (textView, _, _) = makeEditor(text, caret: 1)
        let box = try XCTUnwrap(boxes(in: textView).first)
        let above = try XCTUnwrap(gapAbove(box: box, in: textView, text: text))
        XCTAssertGreaterThanOrEqual(above, 6, "标题与代码块之间至少 6 pt：实测 \(above)")
    }

    /// 空代码块（两条围栏之间没有内容）的底色至少有一行代码高，不能是一条细杠。
    @MainActor
    func testEmptyCodeBlockIsAtLeastOneCodeLineTall() throws {
        let text = "上段\n```swift\n```\n下段"
        let (textView, _, _) = makeEditor(text, caret: 1)
        let box = try XCTUnwrap(boxes(in: textView).first)
        XCTAssertGreaterThanOrEqual(
            box.height, Theme.codeLineHeight - 0.01,
            "空块底色至少一行代码高（\(Theme.codeLineHeight) pt）：实测 \(box.height)"
        )
        let above = try XCTUnwrap(gapAbove(box: box, in: textView, text: text))
        let below = try XCTUnwrap(gapBelow(box: box, in: textView, text: text))
        XCTAssertGreaterThanOrEqual(above, 8, "空块上方同样要留 8 pt：实测 \(above)")
        XCTAssertGreaterThanOrEqual(below, 8, "空块下方同样要留 8 pt：实测 \(below)")
    }

    /// 围栏行折殁仍是 1 pt 行高（S65 / S77 的契约，issue #61 的矩阵里也钉着）。
    @MainActor
    func testFenceStillCollapsesToOnePoint() {
        let text = "首段\n```swift\nlet a = 1\n```\n尾段"
        let (textView, _, _) = makeEditor(text, caret: 1)
        let fence = paragraphStyle(at: offset(of: "```swift", in: text), in: textView)
        XCTAssertEqual(fence?.minimumLineHeight ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(fence?.maximumLineHeight ?? 0, 1, accuracy: 0.01)
        XCTAssertLessThan(font(at: offset(of: "```swift", in: text), in: textView)?.pointSize ?? 99, 1)
        // 段间距只是加在折殁行上，行高契约不变。
        XCTAssertEqual(fence?.paragraphSpacingBefore ?? 0, Theme.codeBlockSpacingBefore, accuracy: 0.01)
        XCTAssertTrue(CollapsedPrefix.ranges(in: MarkdownStyler.scan(text)).isEmpty, "围栏行不是折叠前缀")
    }

    // MARK: - R2 容器里的围栏

    /// 引用里的围栏块：围栏行折殁、语言认得出来、关键字照旧上色（H10 / H14）。
    @MainActor
    func testQuoteFencedBlockKeepsFenceCollapsedAndLanguage() {
        let text = "> ```swift\n> let a = 1\n> ```\n\n尾段"
        let (textView, _, _) = makeEditor(text, caret: offset(of: "尾段", in: text))
        let regions = MarkdownStyler.codeBlockRegions(in: text, spans: MarkdownStyler.analyze(text))
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions.first?.language, "swift", "引用里的围栏语言要认出来")

        let fence = offset(of: "```swift", in: text)
        XCTAssertLessThan(font(at: fence, in: textView)?.pointSize ?? 99, 1, "围栏行压宽")
        XCTAssertEqual(paragraphStyle(at: fence, in: textView)?.maximumLineHeight ?? 0, 1, accuracy: 0.01,
                       "围栏行行高 1 pt（S65）")
        XCTAssertLessThan(color(at: fence, in: textView)?.alphaComponent ?? 1, 0.01, "围栏行透明")

        let keyword = offset(of: "let", in: text)
        XCTAssertTrue(
            sameColor(color(at: keyword, in: textView), Theme.tokenKeyword),
            "引用里的关键字要上色（修前整块按引用次级色）"
        )
        XCTAssertEqual(
            font(at: keyword, in: textView)?.pointSize ?? 0, Theme.codeFont.pointSize, accuracy: 0.01,
            "引用里的代码行按代码字号，不被引用的正文字号顶掉"
        )
        XCTAssertEqual(textView.string, text, "只改属性，正文一个字符不动")
    }

    /// 列表标记行上的围栏（`- ```swift` / `1. ```swift`）：同一条判据。
    @MainActor
    func testListFencedBlockKeepsFenceCollapsedAndLanguage() {
        for marker in ["- ", "1. "] {
            let text = "\(marker)```swift\n   let a = 1\n   ```\n\n尾段"
            let (textView, _, _) = makeEditor(text, caret: offset(of: "尾段", in: text))
            let regions = MarkdownStyler.codeBlockRegions(in: text, spans: MarkdownStyler.analyze(text))
            XCTAssertEqual(regions.first?.language, "swift", "\(marker) 开头的围栏语言要认出来")
            let fence = offset(of: "```swift", in: text)
            XCTAssertEqual(paragraphStyle(at: fence, in: textView)?.maximumLineHeight ?? 0, 1, accuracy: 0.01,
                           "\(marker)：围栏行行高 1 pt")
            let keyword = offset(of: "let", in: text)
            XCTAssertTrue(
                sameColor(color(at: keyword, in: textView), Theme.tokenKeyword),
                "\(marker)：关键字要上色"
            )
            XCTAssertTrue(
                MarkdownStyler.listMarkers(in: text).isEmpty,
                "\(marker)：围栏行不画项目符号，也不参与前缀吸附（S77）"
            )
        }
    }

    /// 缩进写在列表项下面的围栏块（`- 甲` 换行再写围栏）仍认得出来。
    @MainActor
    func testIndentedFenceUnderListItemKeepsLanguage() {
        let text = "- 列表项\n  ```swift\n  let a = 1\n  ```\n\n尾段"
        let regions = MarkdownStyler.codeBlockRegions(in: text, spans: MarkdownStyler.analyze(text))
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions.first?.language, "swift")
        let fences = MarkdownStyler.codeFenceLines(in: text, spans: MarkdownStyler.analyze(text))
        XCTAssertEqual(fences.count, 2)
        XCTAssertTrue(fences[0].startsBlock)
        XCTAssertTrue(fences[1].endsBlock)
    }

    /// 围栏行在容器里仍是「光标进去就露原文」（S65 / S77 / S83 不变）。
    @MainActor
    func testCaretEntersQuoteFenceLineAndRestoresSource() {
        let text = "> ```swift\n> let a = 1\n> ```\n\n尾段"
        let fence = offset(of: "```swift", in: text)

        // 围栏行不属于折叠前缀（S77）：它靠「光标进段露源码」，不靠吸附。
        let collapsed = CollapsedPrefix.ranges(in: MarkdownStyler.scan(text))
        XCTAssertFalse(
            collapsed.contains { NSLocationInRange(fence, $0) },
            "围栏行不在折叠前缀里：\(collapsed)"
        )

        let (revealed, _, _) = makeEditor(text, caret: fence + 1)
        XCTAssertGreaterThan(color(at: fence, in: revealed)?.alphaComponent ?? 0, 0.1, "光标进来字色要恢复")
        XCTAssertEqual(
            font(at: fence, in: revealed)?.pointSize ?? 0, Theme.codeFont.pointSize, accuracy: 0.01,
            "光标进来字号回代码字号"
        )
        XCTAssertEqual(
            paragraphStyle(at: fence, in: revealed)?.maximumLineHeight ?? 99, 0, accuracy: 0.01,
            "光标进来不再压行高（折殁时 maxLineHeight = 1）"
        )
        let caretHeight = revealed.firstRect(
            forCharacterRange: NSRange(location: fence + 1, length: 0), actualRange: nil
        ).height
        XCTAssertGreaterThan(caretHeight, 10, "插入点框要有正文那么高：实测 \(caretHeight)")
        XCTAssertEqual(revealed.string, text, "露出态不许改正文")
    }

    // MARK: - R3 引用 / 列表只给缩进

    /// 引用里的代码行保留代码块的段落样式（行距 2、左缩进 10），不被引用样式（行距 4、缩进 0）压平。
    @MainActor
    func testCodeLineInsideQuoteKeepsCodeParagraphStyle() {
        let text = "> 引用里贴代码\n> ```swift\n> let a = 1\n> ```\n\n尾段"
        let (textView, _, _) = makeEditor(text, caret: offset(of: "尾段", in: text))
        let codeLine = offset(of: "let a", in: text)
        let style = paragraphStyle(at: codeLine, in: textView)
        XCTAssertEqual(style?.lineSpacing ?? -1, 2, accuracy: 0.01, "代码行行距仍是 2（修前被引用撑到 4）")
        XCTAssertEqual(style?.firstLineHeadIndent ?? -1, 10, accuracy: 0.01, "代码行左缩进仍是 10（修前归零）")
        XCTAssertEqual(style?.headIndent ?? -1, 10, accuracy: 0.01)
        XCTAssertEqual(font(at: codeLine, in: textView)?.pointSize ?? 0, Theme.codeFont.pointSize, accuracy: 0.01,
                       "代码字号不变")
    }

    /// 引用里的标题保留标题的段前距（修前整块被引用样式压成 0）。
    @MainActor
    func testHeadingInsideQuoteKeepsParagraphSpacingBefore() {
        let text = "> ## 引用标题\n> ```swift\n> let a = 1\n> ```\n\n尾段"
        let (textView, _, _) = makeEditor(text, caret: offset(of: "尾段", in: text))
        let heading = offset(of: "## 引用标题", in: text)
        let style = paragraphStyle(at: heading, in: textView)
        XCTAssertEqual(style?.paragraphSpacingBefore ?? 0, 16, accuracy: 0.01, "二级标题段前距 16 pt")
        XCTAssertEqual(style?.paragraphSpacing ?? 0, 6, accuracy: 0.01, "标题段后距 6 pt")
        // 标题区间只盖正文（`## ` 前缀单独压宽，issue #60 R6），标题字号量在「引」上。
        let title = offset(of: "引用标题", in: text)
        XCTAssertEqual(font(at: title, in: textView)?.pointSize ?? 0, Theme.headingFont(level: 2).pointSize,
                       accuracy: 0.01, "标题字号不变")
    }

    /// 引用正文行仍按引用排（行距 4、段后 8），并且引用前缀照旧压宽。
    @MainActor
    func testQuoteBodyLineKeepsQuoteParagraph() {
        let text = "> 第一行引用\n> 第二行引用\n\n尾段"
        let (textView, _, _) = makeEditor(text, caret: offset(of: "尾段", in: text))
        let second = offset(of: "第二行引用", in: text)
        let style = paragraphStyle(at: second, in: textView)
        XCTAssertEqual(style?.lineSpacing ?? -1, 4, accuracy: 0.01, "引用正文行距 4")
        XCTAssertEqual(style?.paragraphSpacing ?? -1, 8, accuracy: 0.01, "引用正文段后距 8")
        let prefix = offset(of: "> 第二行", in: text)
        let kern = textView.textStorage?.attribute(.kern, at: prefix, effectiveRange: nil) as? CGFloat
        XCTAssertLessThan(kern ?? 0, -1, "引用前缀压宽（正文字号 + 负 kern），实测 kern=\(String(describing: kern))")
        XCTAssertFalse(
            MarkdownStyler.quoteMarks(in: text).isEmpty,
            "竖线仍然按整块画"
        )
    }

    // MARK: - AI 气泡

    /// 两段之间的视觉空隙：上一段的段后距 + 下一段首行上方的行距。
    @MainActor
    private func paragraphGap(first: Int, second: Int, in textView: EditorTextView) -> CGFloat? {
        guard let a = extentOfLine(at: first, in: textView),
              let b = extentOfLine(at: second, in: textView) else { return nil }
        return b.top - a.bottom
    }

    /// 气泡字号取面板字号，不搬正文 16.5 pt；段距也跟着缩到正文段距以内。
    func testBubbleAppearanceDerivesFromPanelSize() {
        let settings = AppearanceSettings()
        let bubble = ChatBubbleLayout.appearance(from: settings)
        XCTAssertEqual(bubble.bodySize, settings.panelSize, accuracy: 0.001, "气泡字号 = 面板字号")
        XCTAssertLessThan(bubble.bodySize, settings.bodySize, "气泡比正文小")
        XCTAssertLessThan(bubble.lineSpacing, settings.lineSpacing, "行距按同一比例缩")
        XCTAssertGreaterThanOrEqual(bubble.paragraphSpacing, 0)
        XCTAssertLessThanOrEqual(
            bubble.paragraphSpacing + bubble.lineSpacing, settings.paragraphSpacing + 0.001,
            "段间空隙不超过正文的 9 pt"
        )
        XCTAssertEqual(bubble.fontFamily, settings.fontFamily, "字体族跟随正文设置")
        XCTAssertEqual(bubble.themeColor, settings.themeColor)

        // 面板字号调到最小（11 pt）也不许被正文的 13 pt 下限抬上去。
        var small = settings
        small.panelSize = AppearanceSettings.panelSizeRange.lowerBound
        XCTAssertEqual(
            ChatBubbleLayout.appearance(from: small).bodySize, 11, accuracy: 0.001,
            "面板 11 pt 就按 11 pt 排"
        )
    }

    /// 气泡里段与段之间空半行到一行，远小于正文编辑区的间距。
    @MainActor
    func testBubbleParagraphGapIsHalfToFullLine() throws {
        let text = "第一段正文\n第二段正文"
        let panelWidth: CGFloat = 170

        let second = offset(of: "第二段正文", in: text)
        let (note, _, _) = makeEditor(text, width: panelWidth, caret: 1)
        let noteGap = try XCTUnwrap(paragraphGap(first: 0, second: second, in: note))

        let (bubble, _, _) = makeEditor(
            text, width: panelWidth, caret: 1,
            appearance: ChatBubbleLayout.appearance(from: AppearanceSettings()), compact: true
        )
        let bubbleGap = try XCTUnwrap(paragraphGap(first: 0, second: second, in: bubble))

        XCTAssertLessThanOrEqual(bubbleGap, 9.01, "气泡段间空隙不超过正文段距 9 pt：实测 \(bubbleGap)")
        XCTAssertGreaterThanOrEqual(bubbleGap, 4, "别缩到段落粘在一起：实测 \(bubbleGap)")
        XCTAssertLessThan(bubbleGap, noteGap * 0.75, "气泡（\(bubbleGap)）要明显比正文（\(noteGap)）紧")
        XCTAssertEqual(bubble.string, text, "只改排版，正文一个字不动")
    }

    /// 连写两个空行也只是一个段距：空行折成 1 pt，不占一整行。
    @MainActor
    func testBubbleBlankLineRunCollapsesToOneGap() throws {
        let single = "甲\n\n乙"
        let doubled = "甲\n\n\n\n乙"
        let appearance = ChatBubbleLayout.appearance(from: AppearanceSettings())

        let (one, _, _) = makeEditor(single, width: 170, caret: 1, appearance: appearance, compact: true)
        let (two, _, _) = makeEditor(doubled, width: 170, caret: 1, appearance: appearance, compact: true)
        let oneGap = try XCTUnwrap(paragraphGap(first: 0, second: 3, in: one))
        let twoGap = try XCTUnwrap(paragraphGap(first: 0, second: 5, in: two))
        XCTAssertLessThanOrEqual(oneGap, 11, "一个空行只多出一个段距：实测 \(oneGap)")
        XCTAssertLessThanOrEqual(twoGap, oneGap + 2.01, "两个空行不许叠成两段空气：\(twoGap) vs \(oneGap)")
        XCTAssertEqual(two.string, doubled, "空行仍在正文里，只是不占高度")
    }

    /// 整段排版高度：首尾空行在气泡里不该占位。
    @MainActor
    private func documentHeight(in textView: EditorTextView) -> CGFloat {
        guard let manager = textView.textLayoutManager,
              let storage = textView.textStorage, storage.length > 0 else { return 0 }
        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        manager.enumerateTextSegments(in: manager.documentRange, type: .standard, options: []) { _, frame, _, _ in
            top = min(top, frame.minY)
            bottom = max(bottom, frame.maxY)
            return true
        }
        return bottom > top ? bottom - top : 0
    }

    /// 首尾空行不占高度（模型常在开头结尾多留空行），只在渲染侧去掉。
    @MainActor
    func testBubbleTrimsLeadingAndTrailingBlankLines() throws {
        let padded = "\n\n甲\n\n"
        XCTAssertEqual(ChatBubbleLayout.displayText(padded), "甲", "首尾空行去掉")
        XCTAssertEqual(ChatBubbleLayout.displayText("甲\n\n乙"), "甲\n\n乙", "段中间的空行保留（模型的分段意图）")
        XCTAssertEqual(
            ChatBubbleLayout.displayText("```swift\n\nlet a = 1\n```"), "```swift\n\nlet a = 1\n```",
            "代码块里的空行是内容，不动"
        )
        XCTAssertEqual(ChatBubbleLayout.displayText("\n\n\n"), "", "整条都是空行时渲染空")

        let appearance = ChatBubbleLayout.appearance(from: AppearanceSettings())
        let (trimmed, _, _) = makeEditor(
            ChatBubbleLayout.displayText(padded), width: 170, caret: 0, appearance: appearance, compact: true
        )
        // 同一段文字不做处理直接交给渲染器：首尾空行各自占一行（末尾还有 TextKit 的 extra line fragment）。
        let (untrimmed, _, _) = makeEditor(padded, width: 170, caret: 0, appearance: appearance, compact: true)

        let trimmedHeight = documentHeight(in: trimmed)
        let untrimmedHeight = documentHeight(in: untrimmed)
        XCTAssertLessThanOrEqual(trimmedHeight, 18, "去掉首尾空行后只剩一行：实测 \(trimmedHeight)")
        XCTAssertGreaterThanOrEqual(untrimmedHeight, 30, "不去掉时首尾空行真的占位：实测 \(untrimmedHeight)")
        XCTAssertEqual(trimmed.string, "甲")
    }

    /// 气泡内边距四边同值，且不小于 12 pt。
    func testBubblePaddingIsUniformAndAtLeastTwelve() {
        XCTAssertGreaterThanOrEqual(ChatBubbleLayout.padding, 12)
    }
}
