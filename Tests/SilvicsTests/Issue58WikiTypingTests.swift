import AppKit
import XCTest
@testable import Silvics

/// issue #58 E3：输入 `[[]]` 之后整篇列表渲染崩掉。
///
/// 现象：某行末尾输入 `[[]]`，整篇复选框 / 项目符号 / 序号全部消失，正文按等宽代码观感重排。
/// 根因不在 Markdown 扫描，而在补全浮层的位置计算把编辑区退回了 TextKit 1 ——
/// 这个用例走真键入链路（`insertText` → 补全浮层 → 重排）把它钉住。
final class Issue58WikiTypingTests: XCTestCase {

    // MARK: - 工具

    private func paragraphStart(_ text: String, line: Int) -> Int {
        let ns = text as NSString
        var offset = 0
        for _ in 0..<line {
            let newline = ns.range(of: "\n", range: NSRange(location: offset, length: ns.length - offset))
            guard newline.location != NSNotFound else { break }
            offset = newline.location + 1
        }
        return offset
    }

    /// 造一个真的编辑器：`Coordinator` 走完 `restyle`，正文按当前外观排好。
    private func makeEditor(
        _ text: String,
        caretLine: Int? = nil,
        completionProvider: @escaping (String, Int) -> [CompletionItem] = { _, _ in [] }
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 440),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 440))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 520, height: 440)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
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
            completionProvider: completionProvider,
            onCreateNote: { _ in nil },
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        if let caretLine {
            textView.setSelectedRange(
                NSRange(location: paragraphStart(text, line: caretLine), length: 0)
            )
        }
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 某段第一视觉行的实际高度（TextKit 2 量出来的行片段，不是字体度量）。
    private func firstLineHeight(_ textView: EditorTextView, line: Int) -> CGFloat? {
        guard let manager = textView.textLayoutManager else { return nil }
        let ns = textView.string as NSString
        let start = paragraphStart(textView.string, line: line)
        guard start < ns.length else { return nil }
        let paragraph = ns.paragraphRange(for: NSRange(location: start, length: 0))
        guard let s = manager.location(manager.documentRange.location, offsetBy: paragraph.location),
              let e = manager.location(s, offsetBy: paragraph.length),
              let range = NSTextRange(location: s, end: e) else { return nil }
        manager.ensureLayout(for: range)
        var height: CGFloat?
        manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
            if height == nil { height = frame.height }
            return true
        }
        return height
    }

    /// 字符 `index` 在视图坐标里的 x。
    private func characterX(_ textView: EditorTextView, at index: Int) -> CGFloat? {
        guard let manager = textView.textLayoutManager else { return nil }
        let ns = textView.string as NSString
        guard ns.length > 0 else { return nil }
        let clamped = min(max(0, index), ns.length - 1)
        guard let location = manager.location(manager.documentRange.location, offsetBy: clamped),
              let fragment = manager.textLayoutFragment(for: location) else { return nil }
        let paragraphStart = ns.paragraphRange(for: NSRange(location: clamped, length: 0)).location
        var base = 0
        for lineFragment in fragment.textLineFragments {
            let length = lineFragment.characterRange.length
            if clamped >= paragraphStart + base, clamped < paragraphStart + base + length {
                let point = lineFragment.locationForCharacter(at: clamped - paragraphStart - base)
                return textView.textContainerOrigin.x + fragment.layoutFragmentFrame.minX + point.x
            }
            base += length
        }
        return nil
    }

    /// 插入点在视图坐标里的矩形。高度就是肉眼看到的光标高。
    private func caretRect(_ textView: EditorTextView, at index: Int) -> NSRect {
        guard let window = textView.window else { return .zero }
        let screen = textView.firstRect(
            forCharacterRange: NSRange(location: index, length: 0), actualRange: nil
        )
        return textView.convert(window.convertFromScreen(screen), from: nil)
    }

    /// 某一行正文（跳过行首整段前缀）在视图坐标里的左缘。
    private func bodyLeft(_ textView: EditorTextView, line: Int) -> CGFloat? {
        let text = textView.string
        let start = paragraphStart(text, line: line)
        let skip = MarkdownStyler.listMarkers(in: text)
            .first { $0.markerRange.location == start }?
            .markerRange.length ?? 0
        return characterX(textView, at: start + skip)
    }

    /// 该行正文的理论左缘：容器左缘 + 行片段留白 + 层级缩进。
    private func expectedBodyLeft(_ textView: EditorTextView, level: Int) -> CGFloat {
        textView.textContainerOrigin.x
            + (textView.textContainer?.lineFragmentPadding ?? 5)
            + ListLayout.offset(level: level)
    }

    private func assertClose(
        _ got: CGFloat?,
        _ expected: CGFloat,
        _ message: String,
        accuracy: CGFloat = 0.5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let got else { return XCTFail("量不到位置：\(message)", file: file, line: line) }
        XCTAssertEqual(
            got, expected, accuracy: accuracy,
            "\(message)（实际 \(got)，期望 \(expected)）", file: file, line: line
        )
    }

    private let threeKinds = """
    - 无序一级
    1. 有序一级
    - [ ] 待办一级
      - 无序二级
      1. 有序二级
      - [ ] 待办二级
        - 无序三级
        1. 有序三级
        - [ ] 待办三级
    """

    // MARK: - E3 输入 `[[]]` 之后整篇列表渲染崩掉

    /// 根因：补全浮层的位置原来用 `NSTextView.layoutManager`（TextKit 1）算。
    /// 在 TextKit 2 的视图上读那个属性会让 AppKit 把整篇退回 TextKit 1
    /// （`textLayoutManager` 变 nil），此后所有靠 `firstLineFrame` 的装饰都不再绘制：
    /// 项目符号、序号、待办复选框整篇消失，正文按 TextKit 1 重排（issue #58 E3）。
    func testE3WikiCompletionKeepsTextKit2Layout() {
        let items = [
            CompletionItem(id: "n-1", title: "甲", status: .seedling, backlinkCount: 0, isCreate: false),
            CompletionItem(id: "n-2", title: "乙", status: .seedling, backlinkCount: 0, isCreate: false),
        ]
        let text = "## 待办\n- [ ] 一\n- 二\n1. 三\n末尾"
        let (textView, _, _) = makeEditor(text, caretLine: 4) { _, _ in items }

        // 真链路键入 `[` `[`：第二个 `[` 之后光标前是一段未闭合的 `[[`，补全浮层弹出。
        let end = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: end, length: 0))
        for character in "[[" {
            textView.insertText(String(character), replacementRange: textView.selectedRange())
        }
        textView.layoutSubtreeIfNeeded()

        XCTAssertTrue(textView.string.hasSuffix("[[]]"), "自动补 `]` 之后正文尾部是 `[[]]`（实际 \(textView.string.suffix(6).debugDescription)）")
        XCTAssertNotNil(textView.textLayoutManager, "弹出补全浮层不许把编辑区退回 TextKit 1")
        XCTAssertEqual(textView.listMarkers.count, 3, "列表标记一条都不许少")
        XCTAssertEqual(textView.todoCheckboxCount, 1, "待办复选框还要在")
        XCTAssertGreaterThanOrEqual(firstLineHeight(textView, line: 1) ?? 0, 10, "列表行还要能量得到行高")
    }

    /// 浮层位置仍要贴在光标上：`firstRect` 换成 TextKit 2 之后不能算成 (0,0)。
    func testE3CompletionAnchorStaysNearCaret() {
        let items = [CompletionItem(id: "n-1", title: "甲", status: .seedling, backlinkCount: 0, isCreate: false)]
        let text = "- [ ] 甲\n末尾[["
        let (textView, _, coordinator) = makeEditor(text, caretLine: 1) { _, _ in items }
        let caret = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        textView.layoutSubtreeIfNeeded()

        let anchor = coordinator.caretAnchorRect(in: textView)
        let caretMeasure = caretRect(textView, at: caret)
        XCTAssertGreaterThan(anchor.minX, 0, "浮层锚点不能落在视图左缘之外（实际 \(anchor)）")
        assertClose(anchor.minX, caretMeasure.minX, "浮层锚点的 x 要贴着插入点", accuracy: 2)
        assertClose(anchor.minY, caretMeasure.minY, "浮层锚点的 y 要贴着插入点", accuracy: 2)
    }

    /// `[[]]` / `[[ ]]` / `[[|]]` / 未闭合 `[[` 都不许影响其它行的列表标记。
    func testE3ListMarkersUnaffectedByWikiBrackets() {
        let base = "## 待办\n- [ ] 一\n- 二\n1. 三\n> 引用\n末尾"
        let baseline = MarkdownStyler.listMarkers(in: base)
        XCTAssertEqual(baseline.count, 3, "基线是三行列表")

        for suffix in ["[[]]", "[[ ]]", "[[|]]", "[[", "[[甲]]", "[[甲|乙]]"] {
            let text = base + suffix
            let markers = MarkdownStyler.listMarkers(in: text)
            XCTAssertEqual(
                markers.count, baseline.count,
                "正文尾部有「\(suffix)」时列表标记数量不能变（实际 \(markers.count)，基线 \(baseline.count)）"
            )
            XCTAssertEqual(markers.map(\.kind), baseline.map(\.kind), "「\(suffix)」不许改列表种类")
            XCTAssertEqual(markers.map(\.markerRange), baseline.map(\.markerRange), "「\(suffix)」不许改列表区间")
            XCTAssertEqual(MarkdownStyler.scan(text).fences, [], "「\(suffix)」不是围栏")
            XCTAssertEqual(MarkdownStyler.analyze(text).codeBlocks, [], "「\(suffix)」不许让整篇变成代码块")
        }
    }
}
