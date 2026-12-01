import AppKit
import XCTest
@testable import Silvics

/// issue #60 的低优先级三条：
/// - D08：列表项里的代码块不与列表正文同一左缘；
/// - D18：行内代码底色软换行处会断开、且左右没有内边距；
/// - D19：每次重绘都把每个代码块排版一遍，不看可见区（只影响性能，不许改观感）。
final class Issue60LowPriorityTests: XCTestCase {

    // MARK: - 工具

    @MainActor
    private func makeEditor(
        _ text: String,
        width: CGFloat = 520,
        height: CGFloat = 400,
        caret: Int? = nil
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: width, height: height)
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
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(max(0, caret ?? length), length), length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 字符 `index` 在视图坐标里的 x。
    @MainActor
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

    private func offset(of needle: String, in text: String) -> Int {
        (text as NSString).range(of: needle).location
    }

    // MARK: - D08 列表项里的代码块左缘

    /// 列表项里的代码块与列表正文同左缘（围栏缩进 2 / 4 格都要）。
    @MainActor
    func testCodeBlockInsideListItemSharesListBodyLeftEdge() {
        for fenceIndent in [2, 4] {
            let pad = String(repeating: " ", count: fenceIndent)
            let text = "- 列表项正文\n\(pad)```swift\n\(pad)let a = 1\n\(pad)```\n\n尾段"
            let (textView, window, _) = makeEditor(text, caret: offset(of: "尾段", in: text))
            defer { window.orderOut(nil) }
            let body = characterX(textView, at: offset(of: "列", in: text))
            let code = characterX(textView, at: offset(of: "let", in: text))
            print("[D08] 围栏缩进 \(fenceIndent)：列表正文 x=\(body ?? -1) / 代码行 x=\(code ?? -1)")
            guard let body, let code else { return XCTFail("量不到 x") }
            XCTAssertEqual(code, body, accuracy: 1.0,
                           "列表项里的代码行要与列表正文同一左缘（围栏缩进 \(fenceIndent)：差 \(code - body) pt）")
        }
    }

    // MARK: - D18 行内代码底色

    /// 底色矩形要在字形左右各留出内边距。
    @MainActor
    func testInlineCodeBackgroundHasHorizontalPadding() {
        let text = "前文 `代码` 后文"
        let (textView, window, _) = makeEditor(text, caret: offset(of: "后文", in: text))
        defer { window.orderOut(nil) }
        textView.needsDisplay = true
        textView.displayIfNeeded()

        let codeStart = offset(of: "`代码`", in: text) + 1
        let codeEnd = offset(of: "` 后文", in: text)
        let textX = characterX(textView, at: codeStart)
        let textEndX = characterX(textView, at: codeEnd)
        let boxes = textView.inlineCodeBackgroundBoxes()
        print("[D18] 行内代码底色矩形 \(boxes)，字形 x∈[\(textX ?? -1), \(textEndX ?? -1)]，"
              + "内边距 \(Theme.inlineCodePadding) pt")

        guard let box = boxes.first, let textX, let textEndX else { return XCTFail("没画出行内代码底色") }
        XCTAssertLessThanOrEqual(box.minX, textX - Theme.inlineCodePadding + 0.5, "左侧要留出内边距")
        XCTAssertGreaterThanOrEqual(box.maxX, textEndX + Theme.inlineCodePadding - 0.5, "右侧要留出内边距")
        // 底色不再走属性：属性画的底色在 TextKit 2 下没法加内边距。
        XCTAssertNil(
            textView.textStorage?.attribute(.backgroundColor, at: codeStart, effectiveRange: nil),
            "行内代码底色由视图自绘，不再写 `.backgroundColor`"
        )
    }

    /// 软换行：一段行内代码跨两个视觉行时，两行底色要各自画出且上下相接，不能断。
    @MainActor
    func testInlineCodeBackgroundSpansSoftWrappedLines() {
        let long = String(repeating: "软换行", count: 12)
        let text = "前文 `\(long)` 后文"
        let (textView, window, _) = makeEditor(text, width: 300, caret: offset(of: "后文", in: text))
        defer { window.orderOut(nil) }
        textView.needsDisplay = true
        textView.displayIfNeeded()

        let boxes = textView.inlineCodeBackgroundBoxes().sorted { $0.minY < $1.minY }
        print("[D18] 软换行：\(boxes.count) 条底色矩形，y 区间 "
              + "\(boxes.map { "\($0.minY)–\($0.maxY)" })")
        XCTAssertGreaterThanOrEqual(boxes.count, 2, "跨视觉行的行内代码要每行一条底色")
        for index in 1..<max(boxes.count, 1) where index < boxes.count {
            let gap = boxes[index].minY - boxes[index - 1].maxY
            XCTAssertLessThanOrEqual(gap, 0.5, "软换行处两行底色不能断开：间隙 \(gap) pt")
        }
    }

    // MARK: - D19 重绘时的代码块排版

    /// 四十个代码块、一屏只看得见前几个：重绘不许把整篇都 `ensureLayout` 一遍。
    @MainActor
    func testRedrawLaysOutOnlyVisibleCodeBlocks() {
        let blocks = (0..<40).map { "\n```swift\nlet v\($0) = \($0)\n```" }.joined()
        let text = "首段" + blocks
        let (textView, window, _) = makeEditor(text, caret: 1)
        defer { window.orderOut(nil) }
        XCTAssertEqual(textView.codeBlockRanges.count, 40)
        // 真画一遍：`display()` 在无窗口/离屏的测试进程里不一定走到 `drawBackground(in:)`。
        guard let rep = textView.bitmapImageRepForCachingDisplay(in: textView.bounds) else {
            return XCTFail("建不出位图")
        }
        textView.cacheDisplay(in: textView.bounds, to: rep)
        let viewport = textView.textLayoutManager?.textViewportLayoutController.viewportRange
        print("[D19] 视口 viewport=\(String(describing: viewport)) visibleRect=\(textView.visibleRect)")
        let laidOut = textView.debugCodeBlockLayoutCount
        print("[D19] 一次重绘排版的代码块数 = \(laidOut)（共 40 个，视口内的块要算）")
        XCTAssertGreaterThan(laidOut, 0, "看得见的块要算")
        XCTAssertLessThan(laidOut, 40, "视口外的块不该在重绘时排版")
    }
}
