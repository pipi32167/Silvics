import AppKit
import XCTest
@testable import Silvics

/// issue #60 R4（D09）：表头与第一条数据行之间只剩 1 pt，网格线两根相距 1 pt 读成一根粗线。
///
/// 判据两条，都落在实际排版量上：
/// - 表头底线到第一条数据行顶线的空隙与表格内部的行间空隙同量级（不靠目测）；
/// - 表头 / 数据的分界只画一条线：相邻两条横线的间距不小于 6 pt。
final class Issue60TableHeaderTests: XCTestCase {

    private let table = """
    | 项目 | 状态 | 备注 |
    | --- | :---: | --- |
    | 排版 | 未实现 | 三列 |
    | 对齐 | 待验证 | 等宽 |

    尾段
    """

    // MARK: - 工具

    @MainActor
    private func makeEditor(
        _ text: String,
        width: CGFloat = 520,
        caret: Int? = nil
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 400)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        // 这组用例验的是旧渲染（kern 对齐 + 折殁分隔行）的表头空隙与网格线。
        // issue #79 P2a 起默认改成「折行 + 自绘」，旧路径仍在 `tableWrapEnabled = false` 时生效。
        textView.tableWrapEnabled = false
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

    @MainActor
    private func extent(of range: NSRange, in textView: EditorTextView) -> (top: CGFloat, bottom: CGFloat)? {
        guard let manager = textView.textLayoutManager, let storage = textView.textStorage,
              range.length > 0, range.location + range.length <= storage.length else { return nil }
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: textRange)
        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            top = min(top, frame.minY)
            bottom = max(bottom, frame.maxY)
            return true
        }
        guard bottom > top else { return nil }
        return (top, bottom)
    }

    /// caret 停在表格外（尾段）时的四行纵向范围。
    @MainActor
    private func rowExtents(_ textView: EditorTextView) -> [(top: CGFloat, bottom: CGFloat)] {
        guard let block = TableLayout.blocks(in: table).first else { return [] }
        return block.rows.compactMap { extent(of: $0.contentRange, in: textView) }
    }

    // MARK: - 表头与第一条数据行的空隙

    @MainActor
    func testHeaderToFirstDataRowGapIsComparableToBodyRowGap() {
        guard TableLayout.blocks(in: table).first != nil else { return XCTFail("没识别到表格") }
        let (textView, window, _) = makeEditor(table, caret: (table as NSString).length)
        defer { window.orderOut(nil) }
        let extents = rowExtents(textView)
        XCTAssertEqual(extents.count, 4, "四行的纵向范围都要量得到")
        guard extents.count == 4 else { return }

        let headerToFirst = extents[2].top - extents[0].bottom
        let bodyGap = extents[3].top - extents[2].bottom
        print("[R4] 表头底→第一数据行顶 \(headerToFirst) pt；表格内相邻两行 \(bodyGap) pt；"
              + "四行高度 \([extents.map { $0.bottom - $0.top }])")

        // 分隔行折殁成 1 pt 是契约（S66），空隙必须由相邻两行的段间距给。
        XCTAssertGreaterThan(
            headerToFirst, bodyGap + 3,
            "表头与第一条数据行之间要明显宽于表内行距：表头 \(headerToFirst) pt / 行间 \(bodyGap) pt"
        )
        XCTAssertGreaterThanOrEqual(headerToFirst, 6, "表头与第一条数据行之间至少 6 pt：实测 \(headerToFirst)")
        XCTAssertLessThanOrEqual(headerToFirst, 14, "表头与第一条数据行之间不超过 14 pt：实测 \(headerToFirst)")
    }

    // MARK: - 网格横线

    /// 折殁的分隔行代表「表头 / 数据」这条分界：只画一条线，两条相距 1 pt 的线会读成一条粗线。
    func testGridRulesKeepHeaderBoundarySingleAndSeparated() {
        // 四行：表头 / 折殁的分隔行 / 两条数据行。量出来的纵向范围取自上面那条用例的同一条正文。
        let tops: [CGFloat] = [0, 17, 18, 34]
        let bottoms: [CGFloat] = [17, 18, 34, 50]
        let ys = TableLayout.horizontalRuleYs(rowCount: 4, tops: tops, bottoms: bottoms) { $0 == 1 }
        print("[R4] 横向网格线 y = \(ys)")

        XCTAssertEqual(ys.count, 4, "块顶 1 条 + 三条分界，实测 \(ys)")
        // 表头 / 数据的分界落在折殁的分隔行中间（17…18 之间）。
        XCTAssertEqual(ys[1], 17.5, accuracy: 0.01, "表头分界线画在折殁分隔行的中间：实测 \(ys[1])")
        for index in 1..<ys.count {
            XCTAssertGreaterThanOrEqual(
                ys[index] - ys[index - 1], 6,
                "第 \(index) 条横线与前一条相距 \(ys[index] - ys[index - 1]) pt，会读成一条粗线"
            )
        }
    }

    /// 光标进分隔行（露源码）时不再折殁：两条线各画各的，仍在自己的位置上。
    func testGridRulesFollowExpandedDelimiterRow() {
        let tops: [CGFloat] = [0, 17, 34, 50]
        let bottoms: [CGFloat] = [17, 34, 50, 66]
        let ys = TableLayout.horizontalRuleYs(rowCount: 4, tops: tops, bottoms: bottoms) { _ in false }
        XCTAssertEqual(ys.count, 5, "块顶 + 每行底线，实测 \(ys)")
        XCTAssertEqual(ys, [0, 17, 34, 50, 66])
    }
}
