import AppKit
import XCTest
@testable import Silvics

/// issue #80：行尾空白可视化 + 行尾退格整段删。
///
/// 两段各管一件事：
/// - 纯函数（`TrailingWhitespace`）管「哪一段算行尾空白、算硬换行还是多余空白」。
/// - UI（`EditorTextView`）管「只画插入点那一行」与「行尾退格一次删掉整段」。
final class Issue80TrailingWhitespaceTests: XCTestCase {

    // MARK: - 纯函数

    private func marks(_ text: String, skipping: [NSRange] = []) -> [TrailingWhitespace.Mark] {
        TrailingWhitespace.marks(in: text, skipping: skipping)
    }

    /// 行尾正好 2 个 `U+0020` 且后面还有换行符 → 硬换行。
    func testTwoSpacesBeforeNewlineIsHardBreak() {
        let result = marks("甲  \n")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.kind, .hardBreak)
        XCTAssertEqual(result.first?.range, NSRange(location: 1, length: 2))
    }

    func testSingleSpaceIsRedundant() {
        let result = marks("甲 \n")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.kind, .redundant)
        XCTAssertEqual(result.first?.range, NSRange(location: 1, length: 1))
    }

    func testThreeSpacesIsRedundant() {
        let result = marks("甲   \n")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.kind, .redundant)
        XCTAssertEqual(result.first?.range, NSRange(location: 1, length: 3))
    }

    /// 文档最后一行的 2 个空格不构成硬换行：后面没有换行符就没有换行。
    func testTwoSpacesAtEndOfDocumentIsRedundant() {
        let result = marks("甲  ")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.kind, .redundant)
        XCTAssertEqual(result.first?.range, NSRange(location: 1, length: 2))
    }

    /// 同一次扫描里，中间行的 2 个空格是硬换行，末行同样的 2 个空格是多余空白。
    func testOnlyLinesFollowedByNewlineCanBeHardBreak() {
        let result = marks("甲  \n乙  ")
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.first?.kind, .hardBreak)
        XCTAssertEqual(result.last?.kind, .redundant)
        XCTAssertEqual(result.last?.range, NSRange(location: 5, length: 2))
    }

    func testIdeographicSpaceIsRedundant() {
        let result = marks("甲\u{3000}\n")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.kind, .redundant)
        XCTAssertEqual(result.first?.range, NSRange(location: 1, length: 1))
    }

    func testTabIsRedundant() {
        let result = marks("甲\t\n")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.kind, .redundant)
        XCTAssertEqual(result.first?.range, NSRange(location: 1, length: 1))
    }

    /// 全角空格后面再跟 2 个半角空格：运行不是「正好 2 个空格」，仍是多余空白。
    func testFullWidthSpaceMixedWithTwoSpacesIsRedundant() {
        let result = marks("甲\u{3000}  \n")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.kind, .redundant)
        XCTAssertEqual(result.first?.range, NSRange(location: 1, length: 3))
    }

    /// 纯空白行：整行都是行尾空白，覆盖整行，不是硬换行。
    func testBlankLineCoversWholeLine() {
        let result = marks("   \n")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.kind, .redundant)
        XCTAssertEqual(result.first?.range, NSRange(location: 0, length: 3))
    }

    func testMidLineSpacesProduceNothing() {
        XCTAssertTrue(marks("甲 乙\n").isEmpty)
    }

    func testEmptyAndNewlineOnlyTextProduceNothing() {
        XCTAssertTrue(marks("").isEmpty)
        XCTAssertTrue(marks("\n").isEmpty)
        XCTAssertTrue(marks("\n\n").isEmpty)
    }

    /// `\r\n` 的 `\r` 不算行尾空白，也不进区间。
    func testCRLFDoesNotIncludeCarriageReturn() {
        let hard = marks("甲  \r\n")
        XCTAssertEqual(hard.count, 1)
        XCTAssertEqual(hard.first?.kind, .hardBreak)
        XCTAssertEqual(hard.first?.range, NSRange(location: 1, length: 2))

        let single = marks("甲 \r\n")
        XCTAssertEqual(single.count, 1)
        XCTAssertEqual(single.first?.kind, .redundant)
        XCTAssertEqual(single.first?.range, NSRange(location: 1, length: 1))
    }

    /// 围栏代码块区间里的行一条都不产出（代码里的缩进与对齐是内容）。
    func testSkippingRangesProduceNothing() {
        let text = "甲  \n乙 \n"
        let result = marks(text, skipping: [NSRange(location: 0, length: 4)])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.range, NSRange(location: 5, length: 1))
    }

    /// 只保留某一行的标记：插入点在第二行时不返回第一行的。
    func testMarksFilteredByLineRange() {
        let text = "甲  \n乙 \n"
        let all = marks(text)
        XCTAssertEqual(all.count, 2)
        let secondLine = (text as NSString).paragraphRange(for: NSRange(location: 4, length: 0))
        let filtered = TrailingWhitespace.marks(in: all, lineRange: secondLine)
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered.first?.range, NSRange(location: 5, length: 1))
    }

    // MARK: - UI

    /// 造一个真的 `Coordinator`（与 `makeNSView` 同一套接线），撤销走 `EditorUndoStack`。
    ///
    /// 走真实接线而不是手工塞 `trailingWhitespaceMarks`：全文标记由 `Coordinator.restyle`
    /// 算好写进视图，这条链路本身就是被测对象。
    private func makeEditor(
        _ text: String,
        caret: Int? = nil
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 400))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 520, height: 400)
        textView.textContainer?.widthTracksTextView = true
        textView.baseTextInset = NSSize(width: 28, height: 24)
        textView.textContainerInset = textView.baseTextInset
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
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(max(0, caret ?? 0), length), length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    private func caret(_ textView: EditorTextView, at location: Int) {
        textView.setSelectedRange(NSRange(location: location, length: 0))
    }

    func testDotsOnlyOnCaretLine() {
        // 行 1 = 3 个空格，行 2 = 无行尾空白，行 3 = 3 个空格。
        let text = "甲   \n乙\n丙   \n"
        let (textView, _, _) = makeEditor(text, caret: 1)
        XCTAssertEqual(textView.trailingWhitespaceMarks.count, 2, "全文两处行尾空白")

        XCTAssertEqual(textView.trailingWhitespaceDotFrames.count, 3, "插入点在第一行：画 3 个圆点")

        caret(textView, at: 6) // 第二行「乙」之后
        XCTAssertEqual(textView.trailingWhitespaceDotFrames.count, 0, "插入点在没有行尾空白的行：不画")

        caret(textView, at: 9) // 第三行的行尾空白里
        XCTAssertEqual(textView.trailingWhitespaceDotFrames.count, 3, "插入点在第三行：画 3 个圆点")
    }

    /// 行尾正好 2 个空格 → 一个 `↵`，不是两个圆点。
    func testHardBreakDrawsOneMark() {
        let (textView, _, _) = makeEditor("甲  \n乙\n", caret: 1)
        let frames = textView.trailingWhitespaceDotFrames
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames.first?.kind, .hardBreak)
    }

    /// 制表符与全角空格用深一档的颜色。
    func testTabAndFullWidthSpaceAreStrong() {
        let (textView, _, _) = makeEditor("甲\t\n乙\u{3000}\n", caret: 1)
        XCTAssertEqual(textView.trailingWhitespaceDotFrames.count, 1)
        XCTAssertEqual(textView.trailingWhitespaceDotFrames.first?.strong, true)

        caret(textView, at: 4) // 第二行「乙」之后
        XCTAssertEqual(textView.trailingWhitespaceDotFrames.count, 1)
        XCTAssertEqual(textView.trailingWhitespaceDotFrames.first?.strong, true)
    }

    // MARK: - UI：行尾退格整段删

    func testBackwardDeleteRemovesWholeRunInOneStep() {
        let (textView, _, coordinator) = makeEditor("甲   \n乙\n", caret: 4)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲\n乙\n", "行尾 3 个空格一次删掉")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 1, length: 0), "插入点停在原处")

        // 一次 ⌘Z 恢复 3 个空格：证明整段删是**一步**，不是三个字符三步。
        coordinator.commitPendingEdit()
        XCTAssertTrue(coordinator.performUndo())
        XCTAssertEqual(textView.string, "甲   \n乙\n")
    }

    func testBackwardDeleteMidLineRemovesOneCharacter() {
        let (textView, _, _) = makeEditor("甲  乙\n", caret: 1)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "  乙\n", "行中退格只删一个字符")
    }

    /// 整行都是空白时不接管：交给原有逻辑，避免与前缀删除打架。
    func testBackwardDeleteOnBlankLineDoesNotTakeOver() {
        let (textView, _, _) = makeEditor("甲\n   \n乙\n", caret: 5)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲\n  \n乙\n", "纯空白行仍逐字符删")
    }
}
