import AppKit
import XCTest

@testable import Silvics

/// issue #91：父列表项下面跟一行只有标记的空子列表行，父项的字变大（按 H2 排字），
/// 在空子行里敲一个字又恢复正常。
///
/// 根因：`- 白天\n  - ` 被 `swift-markdown` 读成「列表项里的一段 Setext 二级标题」，
/// 「白天」按 H2 排字（16.5 → 23.1 pt）。issue #71 已经定过口径 ——
/// 列表行下面的纯短划线优先读成空列表项 —— 但那条判断依赖「下划线 = 标题区间的最后一行」，
/// 而这里下划线后面还有一条嵌套列表项，cmark 把标题区间一直拖到第 3 行，
/// 于是下划线找不到、#71 的判断根本没跑起来。
///
/// 判据：父项字号必须等于正文字号，段高等于正文段高，且键入前后完全一致。
final class Issue91EmptyChildListTests: XCTestCase {

    private func spans(_ text: String) -> EditorSpans {
        MarkdownStyler.analyze(text, lineScan: MarkdownStyler.scan(text))
    }

    private func levels(_ text: String) -> [Int] {
        MarkdownStyler.listMarkers(in: text).map(\.level)
    }

    // MARK: - 结构：空子列表行不是标题

    /// 用户报的原样正文（父子两行之间没有空行，有就是两个块，复现不出来）。
    func testEmptyChildListLineDoesNotTurnParentIntoHeading() {
        let text = "## 日记\n- 白天\n  - \n  - 继续优化 DreamRealm，主要\n- 晚上回去\n"
        let result = spans(text)

        XCTAssertEqual(
            result.headings.map(\.level), [2],
            "只有 ATX 的 `## 日记` 是标题，父项「白天」不能变成 H2：\(result.headings)"
        )
        XCTAssertTrue(result.setextUnderlines.isEmpty, "空子行的 `-` 不是标题下划线")
        XCTAssertEqual(result.outline.map(\.title), ["日记"], "大纲里不能凭空多一个二级标题")
        XCTAssertEqual(levels(text), [1, 2, 2, 1], "第 2 行是第 1 级，第 3、4 行是第 2 级")
        XCTAssertEqual(
            MarkdownStyler.listMarkers(in: text).map(\.markerRange.location), [6, 11, 16, 39],
            "第 3 行仍是可编辑的空列表项（标记区间落在 `-` 上）"
        )
    }

    /// 同一个 bug 的几种写法：尾部空格有无、后面还有没有兄弟项、缩进到第 3 级、待办、引用里。
    func testEmptyChildListLineVariantsAreNotHeadings() {
        let cases: [(text: String, headings: [Int], levels: [Int], why: String)] = [
            ("- 白天\n  - \n  - 继续优化\n", [], [1, 2, 2], "空子行后面还有一条子项（issue 原样）"),
            ("- 白天\n  - \n- 晚上\n", [], [1, 2, 1], "空子行后面还有一条父项"),
            ("- 白天\n  -\n  - 继续优化\n", [], [1, 2], "空子行没有尾随空格：`-` 后无空格不算列表项（S28）"),
            ("- 白天\n    - \n    - 继续优化\n", [], [1, 3, 3], "第 3 级的空子行"),
            ("- [ ] 白天\n  - [ ] \n  - 继续优化\n", [], [1, 2, 2], "空待办子行"),
            ("## 日记\n- 白天\n  - \n  - 继续优化\n", [2], [1, 2, 2], "前面还有 ATX 标题"),
            ("- 甲\n- 乙\n  - \n", [], [1, 1, 2], "空子行是文末最后一行（issue #71 的写法）"),
            ("- 甲\n  - \n", [], [1, 2], "只有一条父项 + 空子行"),
        ]
        for item in cases {
            let result = spans(item.text)
            XCTAssertEqual(result.headings.map(\.level), item.headings, "\(item.why)：标题层级")
            XCTAssertTrue(result.setextUnderlines.isEmpty, "\(item.why)：不该有标题下划线")
            XCTAssertEqual(levels(item.text), item.levels, "\(item.why)：列表层级")
        }
    }

    /// 真 Setext 标题不能被这条改动带走。
    func testRealSetextHeadingsStillWork() {
        let cases: [(text: String, headings: [Int], underlines: Int, why: String)] = [
            ("甲\n---\n", [2], 1, "段落 + 三个短划线"),
            ("甲\n===\n", [1], 1, "段落 + 等号"),
            ("- 甲\n  ===\n", [1], 1, "列表项里的等号下划线"),
            ("甲\n乙\n---\n", [2], 1, "两行正文 + 短划线"),
            // issue #71 已定的口径：列表行下面 1–3 个短划线一律读成空列表项，
            // 所以「列表项里两行正文 + 短划线」也会被挖掉。与本条 issue 无关，写在这是为了锁住现状。
            ("- 甲\n  乙\n  ---\n", [], 0, "列表项里两行正文 + 短划线（#71 口径：仍按空列表项）"),
            ("## 日记\n某段正文\n", [2], 0, "ATX 标题后面没有下划线"),
            ("## 日记\n---\n", [2], 0, "ATX 标题后面的 `---` 是分隔线，不是下划线"),
        ]
        for item in cases {
            let result = spans(item.text)
            XCTAssertEqual(result.headings.map(\.level), item.headings, "\(item.why)：标题层级")
            XCTAssertEqual(result.setextUnderlines.count, item.underlines, "\(item.why)：下划线个数")
        }
    }

    // MARK: - 排版：父项字号与段高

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

    private func makeEditor(_ text: String, caretLine: Int) -> (EditorTextView, NSWindow) {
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
            completionProvider: { _, _ in [] },
            onRequestNewNote: { _, _, _ in },
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(
            NSRange(location: paragraphStart(text, line: caretLine), length: 0)
        )
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window)
    }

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
        _ = manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
            if height == nil { height = frame.height }
            return false
        }
        return height
    }

    /// 第 `line` 行最后一个可见字符的字号（跳过行尾换行，也跳过压宽的行首标记）。
    private func lineFontSize(_ textView: EditorTextView, line: Int) -> CGFloat? {
        let ns = textView.string as NSString
        var end = paragraphStart(textView.string, line: line)
            + ns.paragraphRange(for: NSRange(location: paragraphStart(textView.string, line: line), length: 0)).length
        while end > 0 {
            let ch = ns.character(at: end - 1)
            guard ch == 0x0A || ch == 0x0D else { break }
            end -= 1
        }
        guard end > 0 else { return nil }
        return (textView.textStorage?.attribute(.font, at: end - 1, effectiveRange: nil) as? NSFont)?.pointSize
    }

    func testParentFontIsBodySizeWithEmptyChildListLine() {
        let withEmptyChild = "## 日记\n- 白天\n  - \n  - 继续优化 DreamRealm，主要\n- 晚上回去\n"
        let withTypedChild = withEmptyChild.replacingOccurrences(of: "  - \n", with: "  - 1\n")

        let (empty, emptyWindow) = makeEditor(withEmptyChild, caretLine: 2)
        let (typed, typedWindow) = makeEditor(withTypedChild, caretLine: 2)

        // 父项「白天」：两种状态下字号都是正文字号。
        let emptySize = lineFontSize(empty, line: 1)
        let typedSize = lineFontSize(typed, line: 1)
        XCTAssertEqual(emptySize ?? -1, Theme.bodySize, accuracy: 0.01, "空子行在时父项被当成 H2 排字")
        XCTAssertEqual(typedSize ?? -1, Theme.bodySize, accuracy: 0.01, "子行有文字时父项应是正文字号")

        // 段高一样：之前空子行态是 28 pt（H2 段高），键入后掉回 20 pt。
        let emptyHeight = firstLineHeight(empty, line: 1)
        let typedHeight = firstLineHeight(typed, line: 1)
        guard let emptyHeight, let typedHeight else {
            return XCTFail("量不到父项段高")
        }
        XCTAssertEqual(
            emptyHeight, typedHeight, accuracy: 0.5,
            "父项段高不能随子行有没有文字变化（空子行 \(emptyHeight)，键入后 \(typedHeight)）"
        )

        // 空子行本身还是「可编辑的空列表项」：标记压宽成 0.1 pt，行高仍由正文字号撑着。
        XCTAssertEqual(firstLineHeight(empty, line: 2) ?? -1, typedHeight, accuracy: 2.0)
        emptyWindow.orderOut(nil)
        typedWindow.orderOut(nil)
    }
}
