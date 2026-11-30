import AppKit
import XCTest
@testable import Silvics

/// issue #58 E2：同一层级下无序 / 有序 / 待办三种列表的标记列与正文左缘。
///
/// 现象：正文左缘一致，但标记列各不相同 —— 序号跑到项目符号 / 复选框列的左边。
/// 这里量的都是真排版坐标（正文左缘用 TextKit 2 的字形位置，复选框用真控件 frame）。
final class Issue58ListMarkerColumnTests: XCTestCase {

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

    // MARK: - E2 三种列表的标记列与正文左缘

    func testE2MarkerColumnIsSharedByAllKinds() {
        let (textView, _, _) = makeEditor(threeKinds, caretLine: 0)
        let lines = threeKinds.components(separatedBy: "\n")
        let markers = MarkdownStyler.listMarkers(in: threeKinds)
        XCTAssertEqual(markers.count, lines.count, "三行一组 × 三级，全部识别成列表")
        let checkboxRightEdges = textView.todoCheckboxFrames.map(\.maxX)
        XCTAssertEqual(checkboxRightEdges.count, 3, "三级待办各一个方框")

        for level in 1...3 {
            let inLevel = markers.filter { $0.level == level }
            XCTAssertEqual(inLevel.count, 3, "第 \(level) 级应有 无序 / 有序 / 待办 各一行")

            // 正文左缘：三种列表必须完全一致，且等于该级左缘
            var lefts: [(ListMarker, CGFloat)] = []
            for marker in inLevel {
                let start = marker.markerRange.location
                guard let x = characterX(textView, at: start + marker.markerRange.length) else {
                    return XCTFail("量不到第 \(level) 级 \(marker.kind) 的正文左缘")
                }
                lefts.append((marker, x))
                assertClose(x, expectedBodyLeft(textView, level: level), "第 \(level) 级正文左缘")
            }
            guard let reference = lefts.first?.1 else { continue }
            for (marker, x) in lefts {
                assertClose(x, reference, "第 \(level) 级 \(marker.kind) 的正文左缘要与其它列表一致", accuracy: 0.2)
            }

            // 标记列：三种列表的标记右缘落在同一条竖线上
            var rightEdges: [(String, CGFloat)] = []
            for (marker, body) in lefts {
                switch marker.kind {
                case .unordered:
                    rightEdges.append(("项目符号", ListLayout.bulletFrame(bodyLeft: body, lineMidY: 0).maxX))
                case .ordered(let number):
                    let label = ListLayout.orderedNumberLabel(number)
                    rightEdges.append(("序号 \(number).", ListLayout.orderedNumberFrame(
                        textWidth: label.size.width, textHeight: label.size.height,
                        bodyLeft: body, lineMidY: 0
                    ).maxX))
                case .todo:
                    // 复选框是 SF Symbol，框比墨迹大一圈留白：用户看到的是墨迹右缘。
                    rightEdges.append(("复选框", ListLayout.checkboxFrame(
                        bodyLeft: body, lineMinY: 0, lineHeight: 0
                    ).maxX - ListLayout.checkboxInkInset))
                }
            }
            guard let column = rightEdges.first?.1 else { continue }
            for (name, edge) in rightEdges {
                assertClose(edge, column, "第 \(level) 级 \(name) 的右缘要落在同一条标记列上", accuracy: 0.2)
            }

            // 真控件：复选框的**墨迹**右缘也必须落在这条列上
            XCTAssertTrue(
                checkboxRightEdges.contains {
                    abs($0 - ListLayout.checkboxInkInset - column) < 1
                },
                "第 \(level) 级的复选框墨迹右缘要落在标记列上（列 x = \(column)，实际 \(checkboxRightEdges)）"
            )
        }
    }

    func testE2OrderedNumberDigitsDoNotMoveBody() {
        let text = "1. 一位数\n10. 两位数\n100. 三位数"
        let (textView, _, _) = makeEditor(text, caretLine: 0)
        let one = bodyLeft(textView, line: 0)
        assertClose(one, expectedBodyLeft(textView, level: 1), "`1.` 的正文左缘")
        assertClose(bodyLeft(textView, line: 1), one ?? 0, "`10.` 的正文左缘不能变")
        assertClose(bodyLeft(textView, line: 2), one ?? 0, "`100.` 的正文左缘不能变")

        // 序号本身按右缘对齐：位数变化只让序号往左长，右缘不动
        let edges = [1, 10, 100].map { number in
            let label = ListLayout.orderedNumberLabel(number)
            return ListLayout.orderedNumberFrame(
                textWidth: label.size.width, textHeight: label.size.height,
                bodyLeft: one ?? 0, lineMidY: 0
            ).maxX
        }
        XCTAssertEqual(Set(edges.map { ($0 * 10).rounded() / 10 }).count, 1, "1 / 10 / 100 的序号右缘要一致（实际 \(edges)）")
    }

    func testE2FirstLevelBodyAlignsWithHeadingAndParagraph() {
        let text = "## 标题\n正文段落\n- 无序\n1. 有序\n- [ ] 待办"
        let (textView, _, _) = makeEditor(text, caretLine: 1)
        let heading = characterX(textView, at: paragraphStart(text, line: 0) + 3)
        let paragraph = characterX(textView, at: paragraphStart(text, line: 1))
        assertClose(heading, expectedBodyLeft(textView, level: 1), "标题正文左缘")
        assertClose(paragraph, expectedBodyLeft(textView, level: 1), "段落正文左缘")
        for line in 2...4 {
            assertClose(bodyLeft(textView, line: line), paragraph ?? 0, "第 \(line) 行的一级列表正文左缘要和段落一致", accuracy: 0.2)
        }
    }

}
