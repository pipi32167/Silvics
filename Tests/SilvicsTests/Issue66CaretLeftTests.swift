import AppKit
import XCTest
@testable import Silvics

/// issue #66：折叠前缀行上，从前缀后的第一格按 `←` 会直接跳到上一行。
///
/// 真因（实测，见 `docs/acceptance` 与提交记录）：前缀被压到 ≈ 0 宽后，前缀内几个插入位的
/// x 与实际位置**不单调**（`上一行\n- 12334` 里前缀 {4,2}，位 5 的 x=36.08 却在位 6 的
/// x=33.02 右边），TextKit 2 的左右移动按几何取「左邻」，于是从位 7（正文第一格之后）
/// 按 `←` 落到位 5（前缀内部），跳过位 6（正文起点）。落到前缀内部后，吸附按
/// 「往左就归到前缀之前」处理，把插入点送到位 3 = 上一行行尾。
///
/// 判据：`←` 在正文里一格一格走，到正文起点停一次；**在**正文起点再按 `←` 才退出这一行。
/// 三种组件（无序 / 有序 / 待办）× 四档缩进 × 首行 / 非首行都要成立。
final class Issue66CaretLeftTests: XCTestCase {

    // MARK: - 工具

    @MainActor
    private func makeEditor(_ text: String) -> (EditorTextView, NSWindow) {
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
        return (textView, window)
    }

    /// 真按键：`keyDown` → `interpretKeyEvents` → `doCommand(by:)`，与用户按的是同一条路。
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

    @MainActor
    private func pressLeft(in textView: EditorTextView, window: NSWindow) throws {
        try pressKey("\u{F702}", keyCode: 123, in: textView, window: window)
    }

    @MainActor
    private func pressRight(in textView: EditorTextView, window: NSWindow) throws {
        try pressKey("\u{F703}", keyCode: 124, in: textView, window: window)
    }

    @MainActor
    private func pressShiftLeft(in textView: EditorTextView, window: NSWindow) throws {
        try pressKey("\u{F702}", keyCode: 123, in: textView, window: window, modifiers: [.shift])
    }

    @MainActor
    private func placeCaret(_ location: Int, in textView: EditorTextView) {
        textView.setSelectedRange(NSRange(
            location: min(location, (textView.string as NSString).length), length: 0
        ))
    }

    /// 前缀区间：`.` 是前缀、`|` 是正文起点，`3` 这类字符是正文。断言按内容拼，不写死数字。
    private struct Line {
        let text: String
        let prefix: NSRange
        var start: Int { prefix.location }
        var end: Int { prefix.location + prefix.length }
        var bodyFirst: Int { end }
        var bodySecond: Int { end + 1 }
    }

    @MainActor
    private func line(_ text: String, in textView: EditorTextView) throws -> Line {
        let prefix = try XCTUnwrap(
            textView.insertionPrefixes.first(where: { $0.location > 0 }),
            "第二行的折叠前缀没解析出来：\(text.debugDescription)"
        )
        return Line(text: text, prefix: prefix)
    }

    // MARK: - A. 三种组件：一次 ← 停在正文起点，再按一次才退出这一行

    /// 无序列表 `- 12334`：`- 1|2334` 按一次 ← 停在正文起点，第二次才去上一行行尾。
    @MainActor
    func testBulletListArrowLeftStopsAtBodyStartFirst() throws {
        try assertLeftWalkBack(text: "上一行\n- 12334", label: "无序列表")
    }

    /// 有序列表 `1. 123`。
    @MainActor
    func testOrderedListArrowLeftStopsAtBodyStartFirst() throws {
        try assertLeftWalkBack(text: "上一行\n1. 123", label: "有序列表")
    }

    /// 待办 `- [ ] 123`（前缀最长，几何误差最大）。
    @MainActor
    func testTodoArrowLeftStopsAtBodyStartFirst() throws {
        try assertLeftWalkBack(text: "上一行\n- [ ] 123", label: "待办")
    }

    /// 缩进 2 / 4 / 6 / 8 空格的四种列表行：同样一格一格退回正文起点。
    @MainActor
    func testIndentedListArrowLeftStopsAtBodyStartFirst() throws {
        for indent in [2, 4, 6, 8] {
            let spaces = String(repeating: " ", count: indent)
            try assertLeftWalkBack(text: "上一行\n\(spaces)- 12345", label: "缩进 \(indent)")
            try assertLeftWalkBack(text: "上一行\n\(spaces)1. 12345", label: "缩进 \(indent) 有序")
            try assertLeftWalkBack(text: "上一行\n\(spaces)- [ ] 123", label: "缩进 \(indent) 待办")
        }
    }

    /// 断言：从「正文第一格之后」连按 `←` → 正文起点 → 上一行行尾 → 上一行内继续走。
    @MainActor
    private func assertLeftWalkBack(text: String, label: String) throws {
        let (textView, window) = makeEditor(text)
        let line = try line(text, in: textView)
        placeCaret(line.bodySecond, in: textView)
        XCTAssertEqual(textView.selectedRange().location, line.bodySecond, "\(label)：起点要落在正文第一格之后")

        try pressLeft(in: textView, window: window)
        XCTAssertEqual(
            textView.selectedRange().location, line.bodyFirst,
            "\(label)：正文第一格之后按 ← 要停在正文起点（第一次）"
        )

        try pressLeft(in: textView, window: window)
        XCTAssertEqual(
            textView.selectedRange().location, 3,
            "\(label)：已经在正文起点，再按 ← 才退出这一行，停到上一行行尾"
        )

        try pressLeft(in: textView, window: window)
        XCTAssertEqual(textView.selectedRange().location, 2, "\(label)：上一行里照常一格一格走")
    }

    /// 文档首行 / 只有一行：第一次 ← 停在正文起点，第二次停住不动，不崩。
    @MainActor
    func testFirstLineArrowLeftStopsAtBodyStartAndStays() throws {
        for text in ["- 12334", "1. 123", "- [ ] 123", "## 标题", "> 引用"] {
            let (textView, window) = makeEditor(text)
            let prefix = try XCTUnwrap(textView.insertionPrefixes.first, "首行前缀没解析：\(text)")
            let end = prefix.location + prefix.length
            placeCaret(end + 1, in: textView)
            try pressLeft(in: textView, window: window)
            XCTAssertEqual(textView.selectedRange().location, end, "\(text)：← 要停在正文起点")
            try pressLeft(in: textView, window: window)
            XCTAssertEqual(textView.selectedRange().location, end, "\(text)：首行再往左没有位置，停在正文起点")
            XCTAssertEqual(textView.string, text, "\(text)：方向键不许改正文")
        }
    }

    /// 空待办行 / 空列表行：正文起点就在行尾，← 越过前缀去上一行，不崩。
    @MainActor
    func testEmptyListLineArrowLeftLeavesLine() throws {
        for text in ["上一行\n- ", "上一行\n- [ ] ", "上一行\n1. "] {
            let (textView, window) = makeEditor(text)
            let prefix = try XCTUnwrap(textView.insertionPrefixes.first(where: { $0.location > 0 }), text)
            placeCaret(prefix.location + prefix.length, in: textView)
            try pressLeft(in: textView, window: window)
            XCTAssertEqual(textView.selectedRange().location, 3, "\(text.debugDescription)：空列表行 ← 退出到上一行行尾")
        }
    }

    // MARK: - B. ⇧← 选区

    /// 从正文第一格之后 ⇧←：只选中正文第一格，不把前缀带进来，也不跳行。
    @MainActor
    func testShiftLeftFromBodySecondSelectsOnlyFirstCharacter() throws {
        for text in ["上一行\n- 12334", "上一行\n1. 123", "上一行\n- [ ] 123"] {
            let (textView, window) = makeEditor(text)
            let line = try line(text, in: textView)
            placeCaret(line.bodySecond, in: textView)
            try pressShiftLeft(in: textView, window: window)
            XCTAssertEqual(
                textView.selectedRange(), NSRange(location: line.bodyFirst, length: 1),
                "\(text.debugDescription)：⇧← 一次只选正文第一格"
            )
        }
    }

    /// 从前缀末尾（正文起点）⇧←：整段带上前缀，不留半个标记。
    @MainActor
    func testShiftLeftFromBodyStartSelectsWholePrefix() throws {
        for text in ["上一行\n- 12334", "上一行\n1. 123", "上一行\n- [ ] 123", "上一行\n      - 12"] {
            let (textView, window) = makeEditor(text)
            let line = try line(text, in: textView)
            placeCaret(line.bodyFirst, in: textView)
            try pressShiftLeft(in: textView, window: window)
            XCTAssertEqual(
                textView.selectedRange(), line.prefix,
                "\(text.debugDescription)：⇧← 要么整段带上前缀，要么整段不带"
            )
        }
    }

    /// 带选区按 ←：收缩选区到左端，不跳行、不改正文。
    @MainActor
    func testArrowLeftWithSelectionCollapsesInsteadOfJumping() throws {
        let text = "上一行\n- 12334"
        let (textView, window) = makeEditor(text)
        let line = try line(text, in: textView)
        textView.setSelectedRange(NSRange(location: line.bodyFirst, length: 3))
        try pressLeft(in: textView, window: window)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: line.bodyFirst, length: 0), "← 收缩到选区左端")
        XCTAssertEqual(textView.string, text, "正文不许动")

        try pressLeft(in: textView, window: window)
        XCTAssertEqual(
            textView.selectedRange().location, 3,
            "已经收缩到正文起点，再按一次才退出这一行"
        )
    }

    // MARK: - C. → 不回归

    /// 正文起点按 → 进正文第一格（issue #61 的 `forwardCaret`）；正文里一格一格往右。
    @MainActor
    func testArrowRightStillEntersBodyFromBodyStart() throws {
        for text in ["上一行\n- 12334", "上一行\n1. 123", "上一行\n- [ ] 123"] {
            let (textView, window) = makeEditor(text)
            let line = try line(text, in: textView)
            placeCaret(line.bodyFirst, in: textView)
            try pressRight(in: textView, window: window)
            XCTAssertEqual(textView.selectedRange().location, line.bodySecond, "\(text.debugDescription)：→ 要进正文第一格")
            try pressRight(in: textView, window: window)
            XCTAssertEqual(textView.selectedRange().location, line.bodySecond + 1, "\(text.debugDescription)：正文里一格一格走")
        }
    }

    /// ← 一次再 → 一次：回到原处（来回不丢位置）。
    @MainActor
    func testLeftThenRightReturnsToSameCaret() throws {
        let text = "上一行\n- 12334"
        let (textView, window) = makeEditor(text)
        let line = try line(text, in: textView)
        placeCaret(line.bodySecond, in: textView)
        try pressLeft(in: textView, window: window)
        try pressRight(in: textView, window: window)
        XCTAssertEqual(textView.selectedRange().location, line.bodySecond, "← 再 → 要回到原位")
    }

    // MARK: - D. 落点纯函数（`CollapsedPrefix.backwardCaret`）

    /// 正文第一格之后退到正文起点；正文起点 `←` 不归它管（退出这一行），`⇧←` 整段带上前缀。
    func testBackwardCaretChoosesBodyStartOrPrefixStart() {
        let prefix = NSRange(location: 4, length: 6)   // 前缀末尾 = 10
        XCTAssertEqual(CollapsedPrefix.backwardCaret(from: 11, in: [prefix], extending: false), 10)
        XCTAssertEqual(CollapsedPrefix.backwardCaret(from: 11, in: [prefix], extending: true), 10)
        XCTAssertNil(
            CollapsedPrefix.backwardCaret(from: 10, in: [prefix], extending: false),
            "正文起点的 ← 要退出这一行，交回 AppKit"
        )
        XCTAssertEqual(
            CollapsedPrefix.backwardCaret(from: 10, in: [prefix], extending: true), 4,
            "正文起点的 ⇧← 把整段前缀带进选区"
        )
        XCTAssertNil(CollapsedPrefix.backwardCaret(from: 12, in: [prefix], extending: true), "正文里 AppKit 自己能走")
        XCTAssertNil(CollapsedPrefix.backwardCaret(from: 4, in: [prefix], extending: true), "前缀起点不归它管")
    }

    /// 首行前缀、空文档：前面没有位置也不能算出负数。
    func testBackwardCaretOnFirstLineAndEmptyDocument() {
        let firstLine = NSRange(location: 0, length: 2)
        XCTAssertEqual(CollapsedPrefix.backwardCaret(from: 3, in: [firstLine], extending: false), 2)
        XCTAssertEqual(CollapsedPrefix.backwardCaret(from: 2, in: [firstLine], extending: true), 0)
        XCTAssertNil(CollapsedPrefix.backwardCaret(from: 0, in: [], extending: false))
        XCTAssertNil(CollapsedPrefix.backwardCaret(from: 0, in: [], extending: true))
    }

    // MARK: - E. 退格不许变

    /// 正文起点退格仍然整段删前缀（issue #61 的行为一个字不动）。
    @MainActor
    func testBackspaceAtBodyStartStillRemovesWholePrefix() {
        let (textView, _) = makeEditor("上一行\n- [ ] 甲")
        let prefix = textView.insertionPrefixes.first(where: { $0.location > 0 })
        guard let prefix else { return XCTFail("待办前缀没解析出来") }
        placeCaret(prefix.location + prefix.length, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "上一行\n甲", "整段前缀一起删")
    }
}
