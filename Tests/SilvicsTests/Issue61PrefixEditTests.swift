import AppKit
import XCTest
@testable import Silvics

/// issue #61：折叠前缀（行首缩进 / 列表 / 待办 / 引用 / 标题）的插入点吸附与整段删除。
///
/// 这些前缀被压到 ≈ 0 宽（`Theme.compressedLinePrefix`），但字符仍在正文里，
/// 插入点本来能落在它们内部：一落进去打字就变成「在标记中间插字」，
/// `- [ ] 甲` 于是不再被识别为待办，复选框整段消失；退格则逐字符啃掉标记，
/// 剩下 `[ ] 甲` 这种半截形状。
///
/// 判据分四组：插入点吸附（A）、整段删除（B）、既有语义不许动（C）、
/// 前缀区间来自当前正文（D，见 `CollapsedPrefix` 的纯函数用例）。
final class Issue61PrefixEditTests: XCTestCase {

    // MARK: - 工具

    @MainActor
    private func makeEditor(
        _ text: String
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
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
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 字符 `index` 在视图坐标里的点。
    @MainActor
    private func point(forCharacterAt index: Int, in textView: EditorTextView) -> NSPoint {
        let ns = textView.string as NSString
        let clamped = min(max(0, index), max(0, ns.length - 1))
        let screen = textView.firstRect(
            forCharacterRange: NSRange(location: clamped, length: 1), actualRange: nil
        )
        let inWindow = (textView.window?.convertPoint(fromScreen: NSPoint(x: screen.midX, y: screen.midY)))
            ?? NSPoint(x: screen.midX, y: screen.midY)
        return textView.convert(inWindow, from: nil)
    }

    /// 点一次：按 AppKit 的落点算法算插入位（`characterIndexForInsertion`），再把选区交给视图。
    ///
    /// 不走 `mouseDown(with:)`：它进去的是「等 mouseUp」的跟踪循环，测试里没有真鼠标抬起，
    /// 会一直阻塞。落点算法与被点后的选区写入这两段都在，缺的只有跟踪循环本身。
    @MainActor
    @discardableResult
    private func click(at point: NSPoint, in textView: EditorTextView) -> NSRange {
        let index = textView.characterIndexForInsertion(at: point)
        textView.setSelectedRange(NSRange(location: min(index, (textView.string as NSString).length), length: 0))
        return textView.selectedRange()
    }

    @MainActor
    @discardableResult
    private func click(atCharacter index: Int, in textView: EditorTextView) -> NSRange {
        click(at: point(forCharacterAt: index, in: textView), in: textView)
    }

    @MainActor
    private func type(_ text: String, into textView: EditorTextView) {
        for ch in text {
            textView.insertText(String(ch), replacementRange: textView.selectedRange())
        }
    }

    @MainActor
    private func pressKey(
        _ characters: String,
        keyCode: UInt16,
        in textView: EditorTextView,
        window: NSWindow,
        modifiers: NSEvent.ModifierFlags = []
    ) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
        textView.keyDown(with: event)
    }

    /// 光标放到某个字符之前（用 `setSelectedRange`，与拖选同一条链路）。
    @MainActor
    private func placeCaret(_ location: Int, in textView: EditorTextView) {
        textView.setSelectedRange(NSRange(
            location: min(location, (textView.string as NSString).length), length: 0
        ))
    }

    @MainActor
    private func todoMarkers(in text: String) -> [ListMarker] {
        MarkdownStyler.listMarkers(in: text).filter(\.isTodo)
    }

    /// 整篇属性摘要：字号 + kern + 字色，用来证明吸附只动选区。
    @MainActor
    private func attributeSignature(of textView: EditorTextView) -> String {
        guard let storage = textView.textStorage, storage.length > 0 else { return "" }
        var out = ""
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attrs, range, _ in
            let font = (attrs[.font] as? NSFont)?.pointSize ?? 0
            let kern = attrs[.kern] as? CGFloat ?? 0
            let color = (attrs[.foregroundColor] as? NSColor)?.alphaComponent ?? 1
            out += "\(range.location)+\(range.length):\(font),\(kern),\(color);"
        }
        return out
    }

    // MARK: - A. 插入点吸附

    /// 点在待办标记内部（`- [ ] ` 的第 4 个字符处）：插入点归到正文起点。
    @MainActor
    func testClickInsideTodoMarkerPutsCaretAtBodyStart() throws {
        let (textView, window, _) = makeEditor("- [ ] 甲")
        let selection = try click(atCharacter: 3, in: textView)
        XCTAssertEqual(selection.location, 6, "插入点不许停在压宽的标记里，要归到正文起点")
        XCTAssertEqual(textView.string, "- [ ] 甲", "点一下不许改正文")
    }

    /// 点行首标记的左缘（列表符号左侧的留白）：同样归到正文起点。
    @MainActor
    func testClickLeftOfListMarkerPutsCaretAtBodyStart() {
        let (textView, _, _) = makeEditor("- 甲")
        let origin = textView.textContainerOrigin
        let bodyPoint = point(forCharacterAt: 2, in: textView)
        let left = click(at: NSPoint(x: origin.x + 1, y: bodyPoint.y), in: textView)
        XCTAssertEqual(left.location, 2, "点在符号左侧的留白上也要落在正文起点")
    }

    /// 点完标记内部立刻打字：待办还在，字加在正文里（issue #61 症状 1）。
    @MainActor
    func testTypingAfterClickInsideTodoMarkerKeepsTodo() throws {
        let (textView, window, _) = makeEditor("- [ ] 甲")
        _ = try click(atCharacter: 3, in: textView)
        type("乙", into: textView)
        XCTAssertEqual(textView.string, "- [ ] 乙甲", "字要加在正文起点，不许插进标记里")
        XCTAssertEqual(todoMarkers(in: textView.string).count, 1, "待办必须还在")
        XCTAssertEqual(todoMarkers(in: textView.string).first?.markerRange.length, 6)
    }

    /// 标题同理：`## ` 内部点一下再打字，标题不消失。
    @MainActor
    func testTypingAfterClickInsideHeadingPrefixKeepsHeading() throws {
        let (textView, window, _) = makeEditor("## 甲")
        _ = try click(atCharacter: 1, in: textView)
        type("乙", into: textView)
        XCTAssertEqual(textView.string, "## 乙甲")
        XCTAssertEqual(MarkdownStyler.headingMarkerRanges(in: textView.string).count, 1, "标题前缀必须还在")
    }

    /// 引用行、有序列表：粘贴式插入（`insertText` 带显式替换区间）也落在正文起点。
    @MainActor
    func testInsertInsideQuotePrefixLandsInBody() throws {
        let (textView, window, _) = makeEditor("> 甲")
        _ = try click(atCharacter: 1, in: textView)
        textView.insertText("乙", replacementRange: textView.selectedRange())
        XCTAssertEqual(textView.string, "> 乙甲")
    }

    /// 选区端点落进前缀：整段包含前缀，不留半截。
    @MainActor
    func testSelectionTouchingPrefixIncludesAllOfIt() {
        let (textView, _, _) = makeEditor("- [ ] 甲")
        textView.setSelectedRange(NSRange(location: 3, length: 2))
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 6), "要么整段包含，要么整段不包含")
    }

    /// ⌘A 仍然选整篇（前缀包含在选区里，不把光标挤到正文起点）。
    @MainActor
    func testSelectAllStillCoversWholeDocument() {
        let text = "- [ ] 甲\n## 乙"
        let (textView, _, _) = makeEditor(text)
        textView.setSelectedRange(NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: (text as NSString).length))
    }

    /// 吸附只改选区：整篇属性一个都不变（S68 的判据不许破）。
    @MainActor
    func testSnappingDoesNotTouchAttributes() throws {
        let (textView, window, _) = makeEditor("## 甲\n- [ ] 乙\n- 丙")
        let before = attributeSignature(of: textView)
        _ = try click(atCharacter: 8, in: textView)
        XCTAssertEqual(attributeSignature(of: textView), before, "吸附不许改排版属性")
    }

    // MARK: - B. 正文起点整段删除

    /// `- [ ] 甲` + 正文起点退格 → `甲`（issue #61 症状 2）。
    @MainActor
    func testBackspaceAtBodyStartRemovesWholeTodoMarker() {
        let (textView, _, _) = makeEditor("- [ ] 甲")
        placeCaret(6, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲", "整段前缀一起删，不留 `[ ] 甲`")
        XCTAssertEqual(textView.selectedRange().location, 0, "光标停在正文起点")
    }

    /// 已勾选的待办一样整段删。
    @MainActor
    func testBackspaceAtBodyStartRemovesCheckedTodoMarker() {
        let (textView, _, _) = makeEditor("- [x] 甲")
        placeCaret(6, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲")
    }

    /// 标题前缀整段删：`## 甲` → `甲`。
    @MainActor
    func testBackspaceAtBodyStartRemovesHeadingPrefix() {
        let (textView, _, _) = makeEditor("## 甲")
        placeCaret(3, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲")
        XCTAssertTrue(MarkdownStyler.headingMarkerRanges(in: textView.string).isEmpty)
    }

    /// 引用前缀整段删：`> 甲` → `甲`。
    @MainActor
    func testBackspaceAtBodyStartRemovesQuotePrefix() {
        let (textView, _, _) = makeEditor("> 甲")
        placeCaret(2, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲")
        XCTAssertTrue(MarkdownStyler.quoteMarks(in: textView.string).isEmpty)
    }

    /// 带缩进的无序列表：缩进与标记一起删。
    @MainActor
    func testBackspaceAtBodyStartRemovesIndentedListPrefix() {
        let (textView, _, _) = makeEditor("  - 甲")
        placeCaret(4, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲")
    }

    /// 多位序号：`10. ` 整段删。
    @MainActor
    func testBackspaceAtBodyStartRemovesOrderedPrefix() {
        let (textView, _, _) = makeEditor("10. 甲")
        placeCaret(4, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲")
    }

    /// 空待办条目：正文起点退格 → 空行（与 S59 回车退出同一条路）。
    @MainActor
    func testBackspaceAtBodyStartEmptiesListLine() {
        let (textView, _, _) = makeEditor("- [ ] ")
        placeCaret(6, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "")
    }

    /// 正文中间退格照旧，一次一个字，不碰前缀。
    @MainActor
    func testBackspaceInsideBodyDeletesOneCharacter() {
        let (textView, _, _) = makeEditor("- [ ] 甲乙")
        placeCaret(8, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "- [ ] 甲")
        XCTAssertEqual(todoMarkers(in: textView.string).count, 1)
    }

    /// 整段删除是一步撤销：⌘Z 一次就回到带前缀的原文，光标回正文起点。
    @MainActor
    func testUndoRestoresRemovedPrefixInOneStep() throws {
        let (textView, _, coordinator) = makeEditor("- [ ] 甲")
        placeCaret(6, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲")
        coordinator.commitPendingEdit()

        XCTAssertTrue(NSApp.sendAction(#selector(EditorTextView.undo(_:)), to: textView, from: nil))
        XCTAssertEqual(textView.string, "- [ ] 甲", "一次 ⌘Z 就要回到带前缀的原文")
        XCTAssertEqual(textView.selectedRange().location, 6)
    }

    /// 前向删除在正文起点：删的是正文第一个字，前缀一个字符不动（不许留半截标记）。
    @MainActor
    func testForwardDeleteAtBodyStartDeletesBodyCharacter() {
        let (textView, _, _) = makeEditor("- [ ] 甲")
        placeCaret(6, in: textView)
        textView.deleteForward(nil)
        XCTAssertEqual(textView.string, "- [ ] ")
        XCTAssertEqual(todoMarkers(in: textView.string).count, 1, "前缀必须完整留着")
    }

    // MARK: - C. 既有语义

    /// ← 在正文起点不许卡死：跳过整段前缀，落到上一行行尾。
    @MainActor
    func testArrowLeftAtBodyStartSkipsToPreviousLineEnd() throws {
        let (textView, window, _) = makeEditor("上一行\n- [ ] 甲")
        placeCaret(10, in: textView)
        XCTAssertEqual(textView.selectedRange().location, 10, "正文起点是合法位置")
        try pressKey("\u{F702}", keyCode: 123, in: textView, window: window)
        XCTAssertEqual(textView.selectedRange().location, 3, "← 要越过整段前缀，停在上一行行尾")
    }

    /// → 从上一行行尾越过前缀，落在正文起点。
    @MainActor
    func testArrowRightCrossesPrefixToBodyStart() throws {
        let (textView, window, _) = makeEditor("上一行\n- [ ] 甲")
        placeCaret(3, in: textView)
        try pressKey("\u{F703}", keyCode: 124, in: textView, window: window)
        XCTAssertEqual(textView.selectedRange().location, 10, "→ 要越过整段前缀，停在正文起点")
    }

    /// 行内标记不参与吸附（S62 的语义一个字不许动）：光标照样能落在 `**` 里面。
    @MainActor
    func testInlineMarkersAreStillReachable() {
        let (textView, _, _) = makeEditor("**甲** 尾巴")
        placeCaret(1, in: textView)
        XCTAssertEqual(textView.selectedRange().location, 1, "行内标记靠「光标落进该段才露定界符」，不许吸附")

        let (linkView, _, _) = makeEditor("[文字](https://example.com)")
        placeCaret(2, in: linkView)
        XCTAssertEqual(linkView.selectedRange().location, 2)
    }

    /// 围栏行、表格行、纯段落行首空格都不参与吸附（它们没被压宽）。
    @MainActor
    func testUncompressedLinesAreNotSnapped() {
        let fence = "```swift\nlet a = 1\n```\n"
        let (fenceView, _, _) = makeEditor(fence)
        placeCaret(1, in: fenceView)
        XCTAssertEqual(fenceView.selectedRange().location, 1, "围栏行整行折叠，光标进段落就露原文")

        let table = "| 甲 | 乙 |\n| --- | --- |\n| 丙 | 丁 |"
        let (tableView, _, _) = makeEditor(table)
        placeCaret(2, in: tableView)
        XCTAssertEqual(tableView.selectedRange().location, 2)

        let (paragraphView, _, _) = makeEditor("  甲")
        placeCaret(1, in: paragraphView)
        XCTAssertEqual(paragraphView.selectedRange().location, 1, "纯段落行首空格是可见字，不吸附")
    }

    /// 源码模式（⌘/）里标记是可见的，插入点照常能落在里面（那是改标记的唯一出口）。
    @MainActor
    func testSourceModeDoesNotSnap() {
        let (textView, _, coordinator) = makeEditor("- [ ] 甲")
        textView.showsSource = true
        coordinator.restyle(force: true)
        placeCaret(3, in: textView)
        XCTAssertEqual(textView.selectedRange().location, 3)
    }

    /// 点在复选框右侧 1–2 px：仍落在正文起点，不插进标记里。
    @MainActor
    func testClickRightNextToCheckboxLandsOnBodyStart() throws {
        let (textView, _, _) = makeEditor("- [ ] 甲")
        textView.layoutSubtreeIfNeeded()
        let box = try XCTUnwrap(textView.todoCheckboxFrames.first, "待办复选框没有画出来")
        let selection = click(at: NSPoint(x: box.maxX + 1.5, y: box.midY), in: textView)
        XCTAssertEqual(selection.location, 6, "点复选框右侧的缝隙也要落在正文起点")
    }

    /// ⌥← 越过整段前缀：不许停在标记里。
    @MainActor
    func testOptionArrowLeftNeverStopsInsidePrefix() throws {
        let text = "上一行\n- [ ] 甲乙"
        let (textView, window, _) = makeEditor(text)
        let bodyStart = (text as NSString).range(of: "甲").location
        placeCaret(bodyStart, in: textView)
        try pressKey("\u{F702}", keyCode: 123, in: textView, window: window, modifiers: [.option])
        let caret = textView.selectedRange().location
        let prefix = try XCTUnwrap(
            MarkdownStyler.listMarkers(in: text).first.map(\.markerRange), "列表标记没解析出来"
        )
        XCTAssertFalse(
            (prefix.location..<(prefix.location + prefix.length)).contains(caret),
            "⌥← 停到了折叠前缀内部（caret=\(caret)、前缀=\(NSStringFromRange(prefix))）"
        )
    }

    /// ⌘A 之后整段替换：前缀跟着一起被替换掉，不会留下孤零零的标记。
    @MainActor
    func testSelectAllThenTypingReplacesEverything() {
        let (textView, _, _) = makeEditor("- [ ] 甲\n## 乙")
        textView.setSelectedRange(NSRange(location: 0, length: (textView.string as NSString).length))
        textView.insertText("新", replacementRange: textView.selectedRange())
        XCTAssertEqual(textView.string, "新")
        XCTAssertTrue(MarkdownStyler.listMarkers(in: textView.string).isEmpty)
        XCTAssertTrue(MarkdownStyler.headingMarkerRanges(in: textView.string).isEmpty)
    }

    /// 点复选框照旧只改勾选态（S39），插入点不参与。
    @MainActor
    func testClickingCheckboxTogglesWithoutMovingCaret() {
        let (textView, _, _) = makeEditor("- [ ] 甲")
        XCTAssertTrue(textView.toggleTodo(at: 0))
        XCTAssertEqual(textView.string, "- [x] 甲")
        XCTAssertTrue(textView.toggleTodo(at: 0))
        XCTAssertEqual(textView.string, "- [ ] 甲")
    }

    // MARK: - D. 前缀区间（纯函数，`CollapsedPrefix`）

    /// 哪些行首元素进吸附、哪些不进，逐条钉住。
    ///
    /// 不进的四类是「字符本来就要露出来」的：纯段落的行首空格、围栏行与表格行
    /// （整行折叠、光标进段落露原文）、行内标记（S62 只在光标落进该段时露定界符）。
    func testPrefixRangesCoverLineMarkersOnly() {
        let cases: [(text: String, expected: [NSRange])] = [
            ("# 甲", [NSRange(location: 0, length: 2)]),
            ("## 甲", [NSRange(location: 0, length: 3)]),
            ("  ## 甲", [NSRange(location: 0, length: 5)]),
            ("#### 甲", []),
            ("- 甲", [NSRange(location: 0, length: 2)]),
            ("  - 甲", [NSRange(location: 0, length: 4)]),
            ("\t- 甲", [NSRange(location: 0, length: 3)]),
            ("1. 甲", [NSRange(location: 0, length: 3)]),
            ("3) 甲", [NSRange(location: 0, length: 3)]),
            ("10. 甲", [NSRange(location: 0, length: 4)]),
            ("100. 甲", [NSRange(location: 0, length: 5)]),
            ("- [ ] 甲", [NSRange(location: 0, length: 6)]),
            ("- [x] 甲", [NSRange(location: 0, length: 6)]),
            ("  - [ ] 甲", [NSRange(location: 0, length: 8)]),
            ("- [ ] ", [NSRange(location: 0, length: 6)]),
            ("> 甲", [NSRange(location: 0, length: 2)]),
            ("> > 甲", [NSRange(location: 0, length: 2)]),
            ("- 前缀 **加粗** 尾巴", [NSRange(location: 0, length: 2)]),
            ("> - 甲", [NSRange(location: 0, length: 2)]),
            ("| - 甲 | 乙 |", []),
            ("`甲`", []),
            ("~~甲~~", []),
            ("![图片](attachments/x.png)", []),
            ("```latex\n\\frac", []),
            ("  甲", []),
            ("```swift\n- 甲\n```", []),
            ("| 甲 | 乙 |\n| --- | --- |", []),
            ("**甲**", []),
            ("[文字](地址)", []),
            ("[[标题]]", []),
            ("#标签", []),
            ("---", []),
        ]
        for item in cases {
            XCTAssertEqual(
                CollapsedPrefix.ranges(in: MarkdownStyler.scan(item.text)),
                item.expected,
                "前缀区间不对：\(item.text.debugDescription)"
            )
        }
    }

    /// 引用块里的每一行都要有自己的前缀（S64）：第二行的偏移从正文里找，不写死。
    func testEveryQuoteLineHasItsOwnPrefix() {
        let text = "> 甲\n> 乙\n> 丙"
        let ns = text as NSString
        let expected = ["甲", "乙", "丙"].map { needle -> NSRange in
            NSRange(location: ns.range(of: "> " + needle).location, length: 2)
        }
        XCTAssertEqual(CollapsedPrefix.ranges(in: MarkdownStyler.scan(text)), expected)
    }

    /// 相交与首尾相接的区间合成一段，空区间丢掉。
    func testMergedJoinsOverlapsAndAdjacentRanges() {
        let merged = CollapsedPrefix.merged([
            NSRange(location: 5, length: 2),
            NSRange(location: 0, length: 2),
            NSRange(location: 2, length: 3),
            NSRange(location: 9, length: 0),
            NSRange(location: 12, length: 2),
        ])
        XCTAssertEqual(
            merged,
            [NSRange(location: 0, length: 7), NSRange(location: 12, length: 2)],
            "首尾相接（0–5 与 5–7）算一段；空区间丢掉；隔开的保留两段"
        )
    }

    func testSnapCaretMovesInteriorToBodyStart() {
        let prefix = NSRange(location: 0, length: 6)
        for index in 0...5 {
            XCTAssertEqual(CollapsedPrefix.snapCaret(index, in: [prefix]), 6, "插入点 \(index) 要归到正文起点")
        }
        XCTAssertEqual(CollapsedPrefix.snapCaret(6, in: [prefix]), 6)
        XCTAssertEqual(CollapsedPrefix.snapCaret(7, in: [prefix]), 7, "正文里的位置不动")
    }

    func testSnapCaretMovingBackwardGoesBeforePrefix() {
        let prefix = NSRange(location: 4, length: 6)
        XCTAssertEqual(
            CollapsedPrefix.snapCaret(7, in: [prefix], movingBackward: true), 3,
            "往左挪进前缀时归到前缀之前（上一行行尾），不能卡在正文起点"
        )
        XCTAssertEqual(
            CollapsedPrefix.snapCaret(3, in: [prefix], movingBackward: true), 3,
            "第一行的前缀前面没有位置，只能归到正文起点"
        )
        let firstLine = NSRange(location: 0, length: 6)
        XCTAssertEqual(CollapsedPrefix.snapCaret(3, in: [firstLine], movingBackward: true), 6)
    }

    func testSnapSelectionIncludesWholePrefix() {
        let prefix = NSRange(location: 0, length: 6)
        XCTAssertEqual(
            CollapsedPrefix.snapSelection(NSRange(location: 3, length: 2), in: [prefix]),
            NSRange(location: 0, length: 6), "端点落进前缀深处 → 整段包含"
        )
        XCTAssertEqual(
            CollapsedPrefix.snapSelection(NSRange(location: 0, length: 6), in: [prefix]),
            NSRange(location: 0, length: 6), "正好圈住前缀不动"
        )
        XCTAssertEqual(
            CollapsedPrefix.snapSelection(NSRange(location: 6, length: 4), in: [prefix]),
            NSRange(location: 6, length: 4), "完全在前缀之后不动"
        )
    }

    func testBackwardDeletionOnlyAtBodyStart() {
        let prefixes = [NSRange(location: 0, length: 6), NSRange(location: 10, length: 4)]
        XCTAssertEqual(CollapsedPrefix.backwardDeletion(at: 6, in: prefixes), prefixes[0])
        XCTAssertEqual(CollapsedPrefix.backwardDeletion(at: 14, in: prefixes), prefixes[1])
        XCTAssertNil(CollapsedPrefix.backwardDeletion(at: 7, in: prefixes), "正文中间不退前缀")
        XCTAssertNil(CollapsedPrefix.backwardDeletion(at: 0, in: prefixes))
    }

    func testForwardDeletionOnlyAtPrefixStart() {
        let prefixes = [NSRange(location: 0, length: 6)]
        XCTAssertEqual(CollapsedPrefix.forwardDeletion(at: 0, in: prefixes), prefixes[0])
        XCTAssertNil(CollapsedPrefix.forwardDeletion(at: 6, in: prefixes), "正文起点前向删除只删正文字符")
    }
}
