import AppKit
import XCTest
@testable import Silvics

/// issue #58 E1：回车后新列表行的行高与插入点高度。
///
/// 现象：待办 / 无序 / 有序行尾回车 → 新行只有行首标记，插入点看不见、行高比上一行小，
/// 敲一个字才恢复。根因与验收都是「排版量出来的数」，所以全部走真的
/// `NoteEditorView.Coordinator`（与 `makeNSView` 同一套接线）。
final class Issue58ListRowHeightTests: XCTestCase {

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

    // MARK: - E1 回车后的空列表行：行高与插入点高度

    /// 空列表行只剩压宽后的标记（0.1 pt 字号）。没有行高下限时实测行高与插入点
    /// 都是 0.0001 pt —— 新行矮一大截、光标几乎看不见，敲一个字才恢复（issue #58 E1）。
    func testE1EmptyListLineKeepsBodyLineHeight() {
        let text = "正文参照行\n- [ ] \n- \n1. \n- [x] \n"
        let (textView, _, _) = makeEditor(text, caretLine: 0)

        guard let body = firstLineHeight(textView, line: 0) else {
            return XCTFail("量不到正文行高")
        }
        XCTAssertGreaterThan(body, 10, "正文行高要能量出来（实际 \(body)）")

        for line in 1...4 {
            assertClose(
                firstLineHeight(textView, line: line), body,
                "第 \(line) 行是空列表行，行高必须与正文行一致"
            )
        }
    }

    /// 插入点高度跟的是行片段高度：行高下限一并解决「光标看不见」。
    func testE1EmptyListLineCaretIsBodyHeight() {
        let text = "正文参照行\n- [ ] \n"
        let (textView, _, _) = makeEditor(text, caretLine: 1)
        let markerEnd = (text as NSString).range(of: "- [ ] ").location + 6
        textView.setSelectedRange(NSRange(location: markerEnd, length: 0))
        textView.layoutSubtreeIfNeeded()

        let bodyCaret = caretRect(textView, at: 3).height
        XCTAssertGreaterThan(bodyCaret, 10, "正文插入点要有高度（实际 \(bodyCaret)）")
        assertClose(caretRect(textView, at: markerEnd).height, bodyCaret, "空列表行的插入点高度必须与正文一致")
    }

    /// 标记压宽到 ≈ 0：正文左缘落在行首（issue #37 / #41 / #50 的回归点）。
    func testE1CompressedMarkerTakesNoHorizontalSpace() {
        for (line, marker) in [(1, "- "), (2, "1. "), (3, "- [ ] ")] {
            let text = "正文参照行\n- 无序\n1. 有序\n- [ ] 待办"
            let (textView, _, _) = makeEditor(text, caretLine: 0)
            assertClose(
                bodyLeft(textView, line: line), expectedBodyLeft(textView, level: 1),
                "「\(marker)」压宽后正文应从行首开始"
            )

            // 对照：标记不压宽时会明显更靠右，证明上面不是恒真
            let visibleWidth = Theme.visibleMarkerWidth(marker)
            XCTAssertGreaterThan(visibleWidth, 5, "对照值要比 0 大得多")
            XCTAssertGreaterThan(
                (bodyLeft(textView, line: line) ?? 0) + visibleWidth - 5, expectedBodyLeft(textView, level: 1),
                "实际位置不能等于「标记照常占宽」的位置"
            )
        }
    }

    /// tab 缩进仍靠 `collapseTabStops`：`\t- 甲` 的正文只按层级右移，不吃制表位。
    func testE1TabIndentStillCollapsesToLevelOffset() {
        let text = "- 顶层\n\t- tab 缩进一项"
        let (textView, _, _) = makeEditor(text, caretLine: 1)
        assertClose(
            bodyLeft(textView, line: 1), expectedBodyLeft(textView, level: 2),
            "tab 缩进不占宽，只按第 2 级的缩进排"
        )
    }

    // MARK: - E1 返工：六种行首前缀的正文左缘与行高

    /// 六种行首标记压宽后的正文左缘都要落在段落左缘上（issue #58 E1 / issue #50）。
    ///
    /// 标记的正文部分用**正文字号**压宽（空行行高与插入点靠它撑着），末尾空白换成 0.1 pt
    /// （负 kern 压到底的两 pt 残差只出在行尾那个字符上）。
    /// 残差已被消掉，所以这里按 0.2 pt 判：余量来自字形整形。
    private func assertPrefixesEndAtParagraphLeftEdge(file: StaticString = #filePath, line: UInt = #line) {
        let text = """
        正文参照行
        - 无序
        - [ ] 待办
        - [x] 已完成
        1. 一位数序号
        10. 两位数序号
        > 引用
        ## 二级标题
        """
        let prefixes = ["- ", "- [ ] ", "- [x] ", "1. ", "10. ", "> ", "## "]
        let (textView, _, _) = makeEditor(text, caretLine: 0)
        let expected = expectedBodyLeft(textView, level: 1)
        for (offset, prefix) in prefixes.enumerated() {
            let start = paragraphStart(text, line: offset + 1)
            assertClose(
                characterX(textView, at: start + (prefix as NSString).length), expected,
                "「\(prefix)」后的正文左缘要落在段落左缘（残差已由末尾空白换 0.1 pt 消掉）",
                accuracy: 0.2, file: file, line: line
            )
        }
        // 空列表行的行高也必须等于正文行高（不靠 minimumLineHeight）
        guard let body = firstLineHeight(textView, line: 0) else {
            return XCTFail("量不到正文行高", file: file, line: line)
        }
        for lineIndex in 1...3 {
            assertClose(
                firstLineHeight(textView, line: lineIndex), body,
                "第 \(lineIndex) 行（只有前缀）行高要与正文一致",
                file: file, line: line
            )
        }
    }

    func testE1EveryLinePrefixEndsAtParagraphLeftEdge() {
        assertPrefixesEndAtParagraphLeftEdge()
    }

    /// 残差与字号无关：14 / 20 pt 下六种前缀同样要落回段落左缘。
    ///
    /// 压宽的两段（正文字号 + 0.1 pt 末尾空白）都随外观重算，没有硬编码的偏移量。
    func testE1EveryLinePrefixEndsAtParagraphLeftEdgeAtOtherSizes() {
        for size in [14.0, 20.0] {
            var settings = AppearanceSettings()
            settings.bodySize = size
            Theme.apply(settings)
            assertPrefixesEndAtParagraphLeftEdge()
        }
        Theme.apply(AppearanceSettings())
    }

}
