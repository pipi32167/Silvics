import AppKit
import XCTest
@testable import Silvics

/// issue #66 续：标题 / 段落下面的列表行，在**真编辑器**上连按 Tab 能到第 5 级，而且一路仍是列表。
///
/// 分工：
/// - `Issue66IndentCommandTests` 量纯函数（改了哪几个字符、到顶不动）；
/// - `Issue66BlockIndentExperimentTests` 量解析（列表行不进 `codeBlocks`）；
/// - 这里量屏幕上看得见的结果：正文左缘每级右移 `ListLayout.levelStep`、字号仍是正文字号
///   （代码块会整段换成等宽 `Theme.codeFont`）、第 5 级之后 Tab 一个字符不动。
///
/// 走的是 `EditorTextView.insertTab` → `Coordinator.indentLine`，与真实按键同一条路
/// （AppKit 把 Tab 键送成 `insertTab:`）；`codeBlockRanges` 用编辑器自己重排后的那一份，
/// 不是测试里另算的。用户实测的那篇日记（`j20261203`）就是「`## 2` 下面一行 `- 12334` 按一次 Tab 就不动了」。
final class Issue66BlockIndentEditorTests: XCTestCase {

    // MARK: - 工具

    private func makeEditor(_ text: String, caretLine: Int) -> (EditorTextView, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 360))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 460, height: 360)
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
            onCreateNote: { _ in nil },
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        // 真实接线在 `NoteEditorView` 的 `makeNSView` 里：AppKit 把 Tab 键送成 `insertTab:`，
        // 它先问 `onIndentLine`。不接这一根，按 Tab 就落回 AppKit 默认的「插一个字面制表符」。
        textView.onIndentLine = { [weak coordinator] action in
            guard let coordinator else { return false }
            return coordinator.indentLine(action)
        }
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(NSRange(location: paragraphStart(text, line: caretLine), length: 0))
        coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()
        return (textView, coordinator)
    }

    private func paragraphStart(_ text: String, line: Int) -> Int {
        let ns = text as NSString
        var offset = 0
        for _ in 0..<line {
            let found = ns.range(of: "\n", range: NSRange(location: offset, length: ns.length - offset))
            guard found.location != NSNotFound else { return offset }
            offset = found.location + 1
        }
        return offset
    }

    private func characterX(_ textView: EditorTextView, at index: Int) -> CGFloat? {
        guard let manager = textView.textLayoutManager else { return nil }
        let ns = textView.string as NSString
        guard ns.length > 0 else { return nil }
        let clamped = min(max(0, index), ns.length - 1)
        guard let location = manager.location(manager.documentRange.location, offsetBy: clamped),
              let fragment = manager.textLayoutFragment(for: location) else { return nil }
        let start = ns.paragraphRange(for: NSRange(location: clamped, length: 0)).location
        var base = 0
        for lineFragment in fragment.textLineFragments {
            let length = lineFragment.characterRange.length
            if clamped >= start + base, clamped < start + base + length {
                let point = lineFragment.locationForCharacter(at: clamped - start - base)
                return textView.textContainerOrigin.x + fragment.layoutFragmentFrame.minX + point.x
            }
            base += length
        }
        return nil
    }

    /// 那一行正文（跳过整段标记）在视图坐标里的 x。
    private func bodyStartX(_ textView: EditorTextView, line: Int) -> CGFloat? {
        let text = textView.string
        let start = paragraphStart(text, line: line)
        let prefix = textView.listMarkers.first { $0.markerRange.location == start }?.markerRange.length ?? 0
        return characterX(textView, at: start + prefix)
    }

    /// 那一行正文的字体（代码块会整段换成 `Theme.codeFont`）。
    private func bodyFont(_ textView: EditorTextView, line: Int) -> NSFont? {
        let text = textView.string
        let start = paragraphStart(text, line: line)
        let prefix = textView.listMarkers.first { $0.markerRange.location == start }?.markerRange.length ?? 0
        return textView.textStorage?.attribute(.font, at: start + prefix, effectiveRange: nil) as? NSFont
    }

    /// 第 `line` 行的原文（不含换行）。
    private func lineText(_ textView: EditorTextView, line: Int) -> String {
        let ns = textView.string as NSString
        let start = paragraphStart(textView.string, line: line)
        let found = ns.range(of: "\n", range: NSRange(location: start, length: ns.length - start))
        let end = found.location == NSNotFound ? ns.length : found.location
        return ns.substring(with: NSRange(location: start, length: end - start))
    }

    // MARK: - 取证用的那篇笔记

    /// 截图里那篇笔记的原文：同一个文档里既有「标题下的第 5 级列表」，也有真正的缩进代码块。
    ///
    /// 用的是取证图的原始正文，所以它同时钉住两件事：列表行不算代码块（否则屏幕上会出现灰底），
    /// 而段落 + 空行 + 4 个空格仍然是代码块（丝灰底与等宽字都该在）。
    func testNoteWithBothADeepListLineAndAnIndentedCodeBlock() {
        let text = """
        ## 2
                - 12334 连按 4 次 Tab 到第 5 级

        ## 对照：缩进代码块（还在）
        甲段

            这是缩进代码块，仍是等宽字 + 灰底

        ## 2 下面那行连按四次的结果对比
        - 第 1 级
          - 第 2 级
            - 第 3 级
              - 第 4 级
                - 第 5 级
        """
        let spans = MarkdownStyler.analyze(text)
        let ns = text as NSString
        let listLine = ns.range(of: "- 12334")
        let codeLine = ns.range(of: "这是缩进代码块")
        XCTAssertEqual(spans.codeBlocks.count, 1, "只剩那个真正的缩进代码块：\(spans.codeBlocks)")
        XCTAssertFalse(
            spans.codeBlocks.contains { NSIntersectionRange($0, listLine).length > 0 },
            "标题下面那行 8 个空格的列表不在 codeBlocks 里"
        )
        XCTAssertTrue(
            spans.codeBlocks.contains { NSIntersectionRange($0, codeLine).length > 0 },
            "同一个文档里的缩进代码块还在"
        )
        // 挖列表行时剩下的残片不能只是换行：那种残片会在屏幕上画一条空灰底。
        for block in spans.codeBlocks {
            XCTAssertFalse(
                ns.substring(with: block).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                "代码块区间里不能只剩空白：\(block)"
            )
        }
    }

    // MARK: - Tab

    /// `## 标题` / 段落 + 空行 + `- 甲`：连按 4 次 Tab 到第 5 级，第 5 次不动，全程不是代码块。
    func testTabsUnderHeadingAndParagraphReachLevelFiveAndStayAList() {
        for (name, prefix) in [("标题", "## 标题\n\n"), ("段落", "段落\n\n")] {
            let text = prefix + "- 甲\n\n收尾"
            let (editor, _) = makeEditor(text, caretLine: 2)
            editor.setSelectedRange(NSRange(location: paragraphStart(text, line: 2), length: 0))
            var previousX = bodyStartX(editor, line: 2) ?? -1
            print("[issue66-tab] \(name)：起手「\(lineText(editor, line: 2))」x=\(previousX)")
            for level in 2...ListLayout.maxLevel {
                editor.insertTab(nil)
                editor.layoutSubtreeIfNeeded()
                let line = lineText(editor, line: 2)
                let x = bodyStartX(editor, line: 2) ?? -2
                print("[issue66-tab] \(name)：第 \(level) 级「\(line)」x=\(x)")
                XCTAssertEqual(
                    line, IndentCommand.indentText(forLevel: level) + "- 甲",
                    "\(name)之后第 \(level) 级：Tab 应加一级（2 个空格）"
                )
                XCTAssertEqual(
                    x - previousX, ListLayout.levelStep, accuracy: 0.5,
                    "\(name)之后第 \(level) 级：正文左缘应右移一格"
                )
                previousX = x
                XCTAssertFalse(
                    editor.codeBlockRanges.contains { NSLocationInRange(paragraphStart(editor.string, line: 2), $0) },
                    "\(name)之后第 \(level) 级：列表行不许落进代码块"
                )
                XCTAssertEqual(
                    bodyFont(editor, line: 2)?.pointSize, Theme.bodySize,
                    "\(name)之后第 \(level) 级：字号仍是正文字号（代码块会换成代码字号）"
                )
            }
            // 第 5 级之后 Tab 一个字符不动 —— 也不能退回去插一个字面 tab。
            let atTop = editor.string
            editor.insertTab(nil)
            editor.layoutSubtreeIfNeeded()
            print("[issue66-tab] \(name)：第 5 级再按一次 →「\(lineText(editor, line: 2))」")
            XCTAssertEqual(editor.string, atTop, "\(name)之后第 5 级到顶，Tab 不改正文")
        }
    }

    /// 用户实测的那篇日记：`## 2` 下面那行 `  - 12334` 一路能到第 5 级，中间几行原样不动。
    func testJournalLineUnderHeadingKeepsItsNeighbours() {
        let text = """
        ## 3

        ## 1

        ## 2
          - 12334
        1. 123
        - [ ] 123
            - 12345
        """
        let line = 5
        let (editor, _) = makeEditor(text, caretLine: line)
        let caret = paragraphStart(text, line: line)
        editor.setSelectedRange(NSRange(location: caret, length: 0))
        for level in 3...ListLayout.maxLevel {
            editor.insertTab(nil)
            editor.layoutSubtreeIfNeeded()
            XCTAssertEqual(
                lineText(editor, line: line), IndentCommand.indentText(forLevel: level) + "- 12334",
                "第 \(level) 级"
            )
        }
        let atTop = editor.string
        editor.insertTab(nil)
        XCTAssertEqual(editor.string, atTop, "第 5 级到顶，正文一个字符不动")
        // 邻居一个字符都不能动：只改被选中那一行的行首缩进。
        XCTAssertEqual(
            editor.string,
            "## 3\n\n## 1\n\n## 2\n        - 12334\n1. 123\n- [ ] 123\n    - 12345"
        )
        XCTAssertFalse(
            editor.codeBlockRanges.contains { NSLocationInRange(paragraphStart(editor.string, line: line), $0) },
            "第 5 级的列表行不是代码块"
        )
    }

    // MARK: - ⇧Tab

    /// ⇧Tab 从第 5 级逐级退回第 1 级：有列表祖先、没有列表祖先两种都成立。
    func testShiftTabWalksBackToLevelOne() {
        for (name, prefix) in [("有列表祖先", "- 甲\n"), ("标题下面", "## 标题\n\n"), ("段落下面", "段落\n\n")] {
            let line = (prefix as NSString).components(separatedBy: "\n").count - 1
            let start = ListLayout.maxLevel > 1 ? IndentCommand.indentText(forLevel: ListLayout.maxLevel) : ""
            let text = prefix + start + "- 甲\n\n收尾"
            let (editor, _) = makeEditor(text, caretLine: line)
            editor.setSelectedRange(NSRange(location: paragraphStart(text, line: line), length: 0))
            for level in stride(from: ListLayout.maxLevel - 1, through: 1, by: -1) {
                editor.insertBacktab(nil)
                editor.layoutSubtreeIfNeeded()
                XCTAssertEqual(
                    lineText(editor, line: line), IndentCommand.indentText(forLevel: level) + "- 甲",
                    "\(name)：⇧Tab 退到第 \(level) 级"
                )
            }
            let atTop = editor.string
            editor.insertBacktab(nil)
            XCTAssertEqual(editor.string, atTop, "\(name)：第 1 级上 ⇧Tab 不改正文")
        }
    }
}
