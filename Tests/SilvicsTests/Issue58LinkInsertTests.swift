import AppKit
import XCTest
@testable import Silvics

/// issue #58 R1：⌘K 把选中文字变成 Markdown 链接。
///
/// 三条分支各自的落点（选区 / 光标）是验收重点：
/// 1. 有选区 + 剪贴板是 http(s) 地址 → `[选中文字](地址)`，选区留在文字上；
/// 2. 有选区 + 剪贴板不是地址 → `[选中文字]()`，光标停在括号内，接着粘贴；
/// 3. 没选区 + 地址 → `[](地址)`，光标停在方括号内，接着输入标题。
///
/// 另有一条编辑区链路用例：⌘K 走真实 `keyDown` → `shouldChangeText` → `replaceCharacters`，
/// 且整次插入只占一步撤销。
final class Issue58LinkInsertTests: XCTestCase {

    private let url = "https://example.com/spaced"

    // MARK: - 纯函数：三条分支

    func testSelectionWithURLWrapsAndKeepsSelectionOnText() {
        let text = "前半段间隔重复后半段"
        let selection = (text as NSString).range(of: "间隔重复")
        let edit = MarkdownLinkInserter.edit(selection: selection, text: text, clipboard: url)

        XCTAssertEqual(edit?.replacement, "[间隔重复](https://example.com/spaced)")
        XCTAssertEqual(edit?.range, selection)
        // 选区停在链接文字上：从 `[` 之后起，长度等于原选区。
        XCTAssertEqual(edit?.selection, NSRange(location: selection.location + 1, length: 4))
    }

    func testSelectionWithoutURLKeepsCaretInsideParentheses() {
        let text = "甲间隔重复乙"
        let selection = (text as NSString).range(of: "间隔重复")
        let edit = MarkdownLinkInserter.edit(
            selection: selection, text: text, clipboard: "随手复制的正文，不是地址"
        )

        XCTAssertEqual(edit?.replacement, "[间隔重复]()")
        // `[间隔重复]()` 里 `(` 与 `)` 之间：位置 = 起点 + 1 个 `[` + 4 个字 + `]` + `(`。
        // 改完的正文 `甲[间隔重复]()乙`：`(` 在 7、`)` 在 8，光标停在 8 —— 括号内部。
        let result = "甲[间隔重复]()乙" as NSString
        XCTAssertEqual(result.substring(with: NSRange(location: 7, length: 1)), "(")
        XCTAssertEqual(edit?.selection, NSRange(location: 8, length: 0))
    }

    func testNoSelectionInsertsEmptyTitleAndPutsCaretInsideBrackets() {
        let edit = MarkdownLinkInserter.edit(
            selection: NSRange(location: 3, length: 0), text: "甲乙丙", clipboard: url
        )

        XCTAssertEqual(edit?.replacement, "[](https://example.com/spaced)")
        XCTAssertEqual(edit?.selection, NSRange(location: 4, length: 0), "光标应停在 `[` 与 `]` 之间")
    }

    func testClipboardWithoutWebAddressCountsAsEmpty() {
        XCTAssertNil(MarkdownLinkInserter.webURL(from: nil))
        XCTAssertNil(MarkdownLinkInserter.webURL(from: "   "))
        XCTAssertNil(MarkdownLinkInserter.webURL(from: "example.com/a"))
        XCTAssertNil(MarkdownLinkInserter.webURL(from: "http://"))
        // 整段复制：网址后面跟着正文，整段不是地址。
        XCTAssertNil(MarkdownLinkInserter.webURL(from: "https://example.com/a 标题"))
        XCTAssertEqual(MarkdownLinkInserter.webURL(from: "  https://example.com/a \n"),
                       "https://example.com/a")
        XCTAssertEqual(MarkdownLinkInserter.webURL(from: "HTTP://example.com/a"), "HTTP://example.com/a")
    }

    func testOutOfBoundsSelectionIsRejected() {
        XCTAssertNil(MarkdownLinkInserter.edit(
            selection: NSRange(location: 2, length: 8), text: "短", clipboard: url
        ))
    }

    // MARK: - 编辑区链路

    private func makeEditor(
        _ text: String,
        selection: NSRange
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 320))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 460, height: 320)
        textView.textContainer?.widthTracksTextView = true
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
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.setSelectedRange(selection)
        return (textView, window, coordinator)
    }

    /// 合成一次 `⌘K`：走真的 `keyDown`，不是直接调 `insertMarkdownLink`。
    private func pressCommandK(_ textView: EditorTextView, window: NSWindow) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil,
            characters: "k", charactersIgnoringModifiers: "k",
            isARepeat: false, keyCode: 40
        ) else { return XCTFail("合成 ⌘K 失败") }
        textView.keyDown(with: event)
    }

    func testCommandKThroughKeyDownWrapsSelectionAndUndoesInOneStep() {
        let text = "前半段间隔重复后半段"
        let selection = (text as NSString).range(of: "间隔重复")
        let (textView, window, coordinator) = makeEditor(text, selection: selection)
        coordinator.clipboardText = { [url] in url }

        pressCommandK(textView, window: window)

        XCTAssertEqual(textView.string, "前半段[间隔重复](https://example.com/spaced)后半段")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: selection.location + 1, length: 4))

        // 整次插入只占一步：一次 ⌘Z 回到原文，栈随即见底，再按也不会继续退。
        NSApp.sendAction(#selector(EditorTextView.undo(_:)), to: textView, from: nil)
        XCTAssertEqual(textView.string, text)
        XCTAssertFalse(textView.canUndoAction?() ?? true, "一步就该撤完")
        NSApp.sendAction(#selector(EditorTextView.undo(_:)), to: textView, from: nil)
        XCTAssertEqual(textView.string, text)
    }

    func testCommandKWithoutSelectionPutsCaretInsideBrackets() {
        let (textView, window, coordinator) = makeEditor("甲乙丙", selection: NSRange(location: 3, length: 0))
        coordinator.clipboardText = { [url] in url }

        pressCommandK(textView, window: window)

        XCTAssertEqual(textView.string, "甲乙丙[](https://example.com/spaced)")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 4, length: 0))
    }

    func testCommandKIgnoresShiftCombination() {
        // `⌘⇧K` 是「转引用」，这里没有提及，正文不该被动。
        let text = "间隔重复"
        let (textView, window, coordinator) = makeEditor(text, selection: NSRange(location: 0, length: 2))
        coordinator.clipboardText = { [url] in url }

        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil,
            characters: "K", charactersIgnoringModifiers: "k",
            isARepeat: false, keyCode: 40
        ) else { return XCTFail("合成 ⌘⇧K 失败") }
        textView.keyDown(with: event)

        XCTAssertEqual(textView.string, text)
    }
}
