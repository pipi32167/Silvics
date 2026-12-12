import AppKit
import XCTest

@testable import Silvics

/// issue #102 第 1 条：第一行是普通段落、第二行是空的无序列表行时，第一行按 H2 排字
/// （16.5 → 23.1 pt），在第二行敲一个字又恢复正常；大纲里还凭空多一个二级标题。
///
/// 根因：CommonMark 规定「首行为空的列表项不能打断段落」。`技术细节包含但不限于\n- `
/// 里第 2 行没被读成列表，cmark 退一步把它当成第 1 行的 Setext 下划线 → H2。
/// 用户在 `- ` 后面敲一个字（`- 12`），列表立刻能打断段落，第 1 行回到正文 —— 同一个
/// 正文只差一个字，字号就跳。
///
/// 判据：下划线行本身如果是一个空列表行（容器前缀之后只剩「一个 `-` + 至少一个空白」），
/// 它不是 Setext 下划线。挖得窄：
/// - 裸 `-`（S29：`-` 后无空白不算列表）仍是真 Setext；
/// - `--` / `---` / `===` 不是列表标记形状，仍是真 Setext；
/// - 规则只管这一行，`1.` / `* ` / `+ ` 本来就不是 Setext 下划线字符。
///
/// issue #71 / #91 定过的口径不变：列表行下面的纯短划线仍按空列表项算。
final class Issue102EmptyListUnderlineTests: XCTestCase {

    private func spans(_ text: String) -> EditorSpans {
        MarkdownStyler.analyze(text, lineScan: MarkdownStyler.scan(text))
    }

    private func levels(_ text: String) -> [Int] {
        MarkdownStyler.listMarkers(in: text).map(\.level)
    }

    // MARK: - 结构：空列表行不是标题下划线

    /// 用户报的原样正文。
    func testEmptyListRowUnderParagraphIsNotUnderline() {
        let text = "技术细节包含但不限于\n- "
        let result = spans(text)

        XCTAssertTrue(result.headings.isEmpty, "`技术细节包含但不限于` 不能变成 H2：\(result.headings)")
        XCTAssertTrue(result.setextUnderlines.isEmpty, "第 2 行的 `- ` 不是下划线：\(result.setextUnderlines)")
        XCTAssertTrue(result.outline.isEmpty, "大纲里不能凭空多一个二级标题")
        XCTAssertEqual(levels(text), [1], "第 2 行仍是第 1 级列表项")
        XCTAssertEqual(
            MarkdownStyler.listMarkers(in: text).map(\.markerRange),
            [NSRange(location: 11, length: 2)],
            "第 2 行是可编辑的空列表项，标记区间落在 `- ` 上"
        )
    }

    /// 同一个 bug 的几种写法：空白种类、缩进、CRLF、引用、行数、后面还有没有别的内容。
    func testEmptyListRowUnderParagraphVariantsAreNotUnderlines() {
        let cases: [(text: String, levels: [Int], why: String)] = [
            ("甲\n- ", [1], "issue 原样：文末没有换行"),
            ("甲\n- \n", [1], "文末有换行"),
            ("甲\n-\t", [1], "tab 当后随空白"),
            ("甲\n-  ", [1], "两个空格"),
            ("甲\n-\t \n", [1], "tab + 空格"),
            // CRLF 只断言「不是标题」。逐行扫描按 `\n` 切行（`WikiScanner.lineRanges`），
            // CRLF 下一行都切不出来，列表行本来就不识别 —— 那是另一处既有缺陷，不在本条范围内。
            ("甲\r\n- \r\n", [], "CRLF 换行：只要求不变成标题"),
            ("甲\n - \n", [1], "1 个空格缩进"),
            ("甲\n  - \n", [2], "2 个空格缩进：第 2 级空条目"),
            ("甲\n   - \n", [2], "3 个空格缩进"),
            ("甲\n乙\n- \n", [1], "两行正文 + 空列表行"),
            ("甲\n- \n尾段\n", [1], "空列表行后面还有一段正文"),
            ("甲\n- \n- \n", [1, 1], "连续两条空列表行（第 1 条是下划线的位置）"),
            ("甲\n- \n乙\n- \n", [1, 1], "两条空列表行各跟一段正文"),
            // 引用行里的 `- ` 在逐行扫描里不算列表（`^[-*+]` 前面只允许缩进），只断言「不是标题下划线」。
            ("> 甲\n> - \n", [], "引用块里的显式前缀"),
            ("> > 甲\n> > - \n", [], "两级引用"),
        ]
        for item in cases {
            let result = spans(item.text)
            XCTAssertTrue(result.headings.isEmpty, "\(item.why)：不该有标题 \(result.headings)")
            XCTAssertTrue(result.setextUnderlines.isEmpty, "\(item.why)：不该有下划线")
            XCTAssertTrue(result.outline.isEmpty, "\(item.why)：不该进大纲")
            XCTAssertEqual(levels(item.text), item.levels, "\(item.why)：列表层级")
        }
    }

    /// ATX 标题后面跟空列表行：本来就没有标题下划线这回事，改动不能把它带进来。
    func testEmptyListRowAfterAtxHeadingStaysAListRow() {
        let text = "# 甲\n- \n"
        let result = spans(text)
        XCTAssertEqual(result.headings.map(\.level), [1], "只有 ATX 的 `# 甲` 是标题")
        XCTAssertTrue(result.setextUnderlines.isEmpty)
        XCTAssertEqual(levels(text), [1])
    }

    // MARK: - 真 Setext 不受影响

    func testRealSetextHeadingsStillWork() {
        let cases: [(text: String, headings: [Int], underlines: Int, why: String)] = [
            ("甲\n-", [2], 1, "裸短划线：`-` 后无空白不算列表（S29），仍按 Setext"),
            ("甲\n-\n", [2], 1, "裸短划线 + 换行"),
            ("甲\n--", [2], 1, "两个短划线不是列表标记"),
            ("甲\n---", [2], 1, "三个短划线"),
            ("甲\n---\n", [2], 1, "三个短划线 + 换行"),
            ("甲\n--- \n", [2], 1, "三个短划线 + 尾随空格"),
            ("甲\n===\n", [1], 1, "等号是一级标题"),
            ("- 甲\n  ===\n", [1], 1, "列表项里的等号下划线"),
            ("甲\n乙\n---\n", [2], 1, "两行正文 + 短划线"),
            ("  甲\n  ---\n", [2], 1, "整体缩进 2 格的 Setext"),
            ("> 甲\n> ---\n", [2], 1, "引用块里的 Setext"),
            ("- 甲\n- 乙\n  ----", [2], 1, "#71 口径：4 个短划线仍按 Setext"),
        ]
        for item in cases {
            let result = spans(item.text)
            XCTAssertEqual(result.headings.map(\.level), item.headings, "\(item.why)：标题层级")
            XCTAssertEqual(result.setextUnderlines.count, item.underlines, "\(item.why)：下划线个数")
        }
    }

    /// issue #71 / #91 的口径原样保留：列表行下面的纯短划线仍是空列表项。
    func testListRowsStillWinOverSetextUnderline() {
        let cases: [(text: String, levels: [Int], why: String)] = [
            ("- 甲\n- 乙\n  - ", [1, 1, 2], "#71：空条目按 Tab"),
            ("- 甲\n- 乙\n  -", [1, 1], "#71：删掉尾空格的空条目"),
            ("- 白天\n  - \n  - 继续优化\n", [1, 2, 2], "#91：父项下面的空子行"),
        ]
        for item in cases {
            let result = spans(item.text)
            XCTAssertTrue(result.headings.isEmpty, "\(item.why)：不该有标题 \(result.headings)")
            XCTAssertTrue(result.setextUnderlines.isEmpty, "\(item.why)：不该有下划线")
            XCTAssertEqual(levels(item.text), item.levels, "\(item.why)：列表层级")
        }
    }

    // MARK: - 排版：段落字号、段高、大纲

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

    @MainActor
    private func makeEditor(
        _ text: String,
        caret: Int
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
            completionProvider: { _, _ in [] },
            onRequestNewNote: { _, _, _ in },
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(max(0, caret), length), length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 第 `line` 行最后一个可见字符的字号（跳过换行，也跳过压宽成 0.1 pt 的行首标记）。
    @MainActor
    private func lineFontSize(_ textView: EditorTextView, line: Int) -> CGFloat? {
        let ns = textView.string as NSString
        let start = paragraphStart(textView.string, line: line)
        guard start < ns.length else { return nil }
        var end = start + ns.paragraphRange(for: NSRange(location: start, length: 0)).length
        while end > start {
            let ch = ns.character(at: end - 1)
            guard ch == 0x0A || ch == 0x0D else { break }
            end -= 1
        }
        guard end > start else { return nil }
        return (textView.textStorage?.attribute(.font, at: end - 1, effectiveRange: nil) as? NSFont)?.pointSize
    }

    @MainActor
    private func lineHeight(_ textView: EditorTextView, line: Int) -> CGFloat? {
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

    /// 插入点落在空列表行末尾（正文起点）后：上一行是正文字号 + 正文段高，且不进大纲。
    @MainActor
    func testParagraphKeepsBodyFontAndStaysOutOfOutline() {
        let text = "技术细节包含但不限于\n- "
        let caret = (text as NSString).length
        let (textView, window, _) = makeEditor(text, caret: caret)
        defer { window.orderOut(nil) }

        XCTAssertEqual(textView.string, text, "渲染不许改正文")
        XCTAssertEqual(
            lineFontSize(textView, line: 0) ?? -1, Theme.bodySize, accuracy: 0.01,
            "第一行必须保持正文字号"
        )
        // 空列表行的标记被压宽（0.1 pt），第二行同样不能有标题段高。
        XCTAssertEqual(
            MarkdownStyler.listMarkers(in: textView.string).map(\.markerRange),
            [NSRange(location: 11, length: 2)],
            "第二行仍是空列表项，不是 Setext 下划线"
        )
        guard let paragraphHeight = lineHeight(textView, line: 0),
              let emptyRowHeight = lineHeight(textView, line: 1) else {
            return XCTFail("量不到段高")
        }
        XCTAssertEqual(paragraphHeight, emptyRowHeight, accuracy: 0.5, "两行段高一致（没有标题段高）")
        XCTAssertTrue(EditorStylePlan.plan(for: text).spans.outline.isEmpty, "大纲里不该有这一行")

        // 空列表行仍可编辑：插入点在 `- ` 之后，行首前缀仍被识别。
        XCTAssertTrue(
            textView.insertionPrefixes.contains(NSRange(location: 11, length: 2)),
            "空列表行的 `- ` 仍是折叠前缀：\(textView.insertionPrefixes)"
        )
    }

    /// 用户报的复现步骤走真按键：回车换行 → 敲 `-` → 敲空格，第一行全程保持正文字号。
    @MainActor
    func testTypingDashSpaceOnNewLineKeepsParagraphAtBodyFont() {
        let text = "技术细节包含但不限于"
        let (textView, window, coordinator) = makeEditor(text, caret: (text as NSString).length)
        defer { window.orderOut(nil) }

        textView.insertNewline(nil)
        textView.insertText("-", replacementRange: textView.selectedRange())
        coordinator.restyle(force: true)
        textView.insertText(" ", replacementRange: textView.selectedRange())
        coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()

        XCTAssertEqual(textView.string, "技术细节包含但不限于\n- ")
        XCTAssertEqual(
            lineFontSize(textView, line: 0) ?? -1, Theme.bodySize, accuracy: 0.01,
            "敲出空列表行后第一行仍是正文字号"
        )
        XCTAssertTrue(
            EditorStylePlan.plan(for: textView.string).spans.outline.isEmpty,
            "敲出空列表行后大纲里不该多一条"
        )
    }

    /// 在空列表行末尾敲 `12`（用户报的复现步骤）：第一行字号不变，光标留在行尾。
    @MainActor
    func testTypingIntoEmptyListRowKeepsParagraphAtBodyFont() {
        let text = "技术细节包含但不限于\n- "
        let caret = (text as NSString).length
        let (textView, window, coordinator) = makeEditor(text, caret: caret)
        defer { window.orderOut(nil) }

        textView.insertText("12", replacementRange: textView.selectedRange())
        coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()

        XCTAssertEqual(textView.string, "技术细节包含但不限于\n- 12")
        XCTAssertEqual(textView.selectedRange().location, (textView.string as NSString).length, "光标行尾")
        XCTAssertEqual(
            lineFontSize(textView, line: 0) ?? -1, Theme.bodySize, accuracy: 0.01,
            "键入后第一行仍是正文字号"
        )
        XCTAssertTrue(EditorStylePlan.plan(for: textView.string).spans.outline.isEmpty)
    }

    /// 空列表行回车退出列表（S 系列既有语义）：第一行仍是正文字号，正文只剩空行。
    @MainActor
    func testEnterOnEmptyListRowKeepsParagraphAtBodyFont() {
        let text = "技术细节包含但不限于\n- "
        let caret = (text as NSString).length
        let (textView, window, coordinator) = makeEditor(text, caret: caret)
        defer { window.orderOut(nil) }

        textView.insertNewline(nil)
        coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()

        XCTAssertEqual(textView.string, "技术细节包含但不限于\n", "空列表行回车等于退出列表")
        XCTAssertEqual(textView.selectedRange().location, (textView.string as NSString).length)
        XCTAssertEqual(
            lineFontSize(textView, line: 0) ?? -1, Theme.bodySize, accuracy: 0.01,
            "回车后第一行仍是正文字号"
        )
    }

    /// 撤销语义不变：在空列表行敲字仍是一步撤销，退回去之后第一行还是正文字号。
    @MainActor
    func testUndoOfTypedCharacterKeepsParagraphAtBodyFont() {
        let text = "技术细节包含但不限于\n- "
        let caret = (text as NSString).length
        let (textView, window, coordinator) = makeEditor(text, caret: caret)
        defer { window.orderOut(nil) }

        textView.insertText("12", replacementRange: textView.selectedRange())
        XCTAssertEqual(textView.string, "技术细节包含但不限于\n- 12")

        NSApp.sendAction(#selector(EditorTextView.undo(_:)), to: textView, from: nil)
        coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()

        XCTAssertEqual(textView.string, text, "一次撤销退回键入前")
        XCTAssertEqual(
            lineFontSize(textView, line: 0) ?? -1, Theme.bodySize, accuracy: 0.01,
            "撤销之后第一行仍是正文字号"
        )
    }
}
