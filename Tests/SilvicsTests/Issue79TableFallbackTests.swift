import AppKit
import XCTest
@testable import Silvics

/// issue #79 P3：多列表的兜底（撑开 + 横滚）、交互边缘（滚动 / 双击 / 三击 / 拖选 / 复制 /
/// 回车 Tab 退格 / 组字）、以及渲染收尾（表头分隔线、空单元格与单列表的高度）。
///
/// 断言全部落在**实际排版量**与**纯函数返回值**上：`columnTextWidth`、`hasHorizontalScroller`、
/// `wrappedTables` 的几何、`selectedRange()`、剪贴板内容。不看截图猜。
///
/// 兜底判据的阈值（13 pt 等宽，`TableWrap.minColumnWidth = 6 × 8.036 = 48.2 pt`）：
/// 34 em = 561 pt 里放得下 11 列（11 × 48.2 = 530），12 列起（578.6）就得撑开。
/// 所以「8 列会触发」不成立：8 列只要 385.7 pt，换行塞得进去。用例按真实阈值写。
final class Issue79TableFallbackTests: XCTestCase {

    /// `lineFragmentPadding` 默认值。
    private let padding: CGFloat = 5
    /// 基础留白。
    private let baseInset: CGFloat = 28

    private var savedAppearance: AppearanceSettings!

    override func setUp() {
        super.setUp()
        savedAppearance = Theme.appearance
        var settings = AppearanceSettings()
        settings.bodySize = 16.5
        Theme.apply(settings)
        EditorStylePlan.reset()
    }

    override func tearDown() {
        Theme.apply(savedAppearance)
        savedAppearance = nil
        EditorStylePlan.reset()
        super.tearDown()
    }

    // MARK: - 用例正文

    private var unit: CGFloat { TableWrap.unitWidth(font: Theme.tableFont) }
    private var minWidth: CGFloat { TableWrap.minColumnWidth(unit: unit) }
    private var cap: CGFloat { AppearanceSettings.columnCap(bodySize: Double(Theme.bodySize)) }

    /// 一张 N 列表，上下各一段普通正文。
    private func tableBody(columns: Int, dataRows: Int = 2) -> String {
        let header = "| " + (1...columns).map { "列\($0)" }.joined(separator: " | ") + " |"
        let delimiter = "| " + (1...columns).map { _ in "---" }.joined(separator: " | ") + " |"
        let rows = (1...dataRows).map { row in
            "| " + (1...columns).map { "r\(row)c\($0)" }.joined(separator: " | ") + " |"
        }
        return """
        开头一段普通正文，用来放一个表格外的选区。

        \(([header, delimiter] + rows).joined(separator: "\n"))

        结尾一段普通正文，也是表格外的段落。
        """
    }

    /// 上下各若干段填充正文：用来把文档撑得比视口高，滚动用例要靠它。
    private func filler(_ count: Int) -> String {
        (1...count).map { "填充正文第 \($0) 段，用来把文档撑得比视口高，滚动后仍然要对齐。" }
            .joined(separator: "\n\n")
    }

    /// 三列表：一格英文单词、一格中文、一格长文本（折行），交互用例都在这张表上跑。
    private let interactBody = """
    开头一段普通正文，用来放一个表格外的选区。

    | 项目 | 状态 | 备注 |
    | --- | --- | --- |
    | alpha beta | 进行中 | 这一格故意写得很长，让它在列宽里折成两行以上，方便验折行之后的命中与选区 |
    | gamma delta | 完成 | 短 |

    结尾一段普通正文，也是表格外的段落。
    """

    // MARK: - 工具

    /// 真 TextKit 2 视图 + 真滚动视图 + 真窗口（与 P2a / P2b 同一套搭法）。
    private func makeEditor(
        _ text: String,
        width: CGFloat = 947,
        height: CGFloat = 700
    ) -> (
        textView: EditorTextView,
        scrollView: NSScrollView,
        window: NSWindow,
        coordinator: NoteEditorView.Coordinator
    ) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false

        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        textView.textContainer?.lineFragmentPadding = padding
        textView.baseTextInset = NSSize(width: baseInset, height: 24)
        textView.textContainerInset = textView.baseTextInset
        textView.managesColumnWidth = true
        textView.limitsLineWidth = true
        textView.insertionPointColor = .labelColor

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: Theme.appearance,
            editable: true,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in },
            compact: false
        )
        let coordinator = parent.makeCoordinator()

        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text
        window.layoutIfNeeded()
        textView.updateColumnLayout()

        coordinator.wire(textView: textView)
        // 真实接线在 `NoteEditorView.makeNSView` 里：AppKit 把 Tab 送成 `insertTab:`，
        // 它先问 `onIndentLine`。不接这一根，按 Tab 就落回 AppKit 默认行为。
        textView.onIndentLine = { [weak coordinator] action in
            guard let coordinator else { return false }
            return coordinator.indentLine(action)
        }
        coordinator.attach(textView: textView, scrollView: scrollView)
        coordinator.restyle(force: true)
        textView.updateColumnLayout()
        textView.layoutSubtreeIfNeeded()
        return (textView, scrollView, window, coordinator)
    }

    /// 视图里第一张表的自绘几何与坐标框架。
    private func firstTable(
        in textView: EditorTextView
    ) throws -> (entry: (range: NSRange, table: WrappedTable), frame: NSRect) {
        let entry = try XCTUnwrap(textView.wrappedTables.first, "没有为这张表算出自绘几何")
        let frame = try XCTUnwrap(textView.wrappedTableFrame(entry), "拿不到表格的坐标框架")
        return (entry, frame)
    }

    /// 格首行某个 x 比例处的点（视图坐标）。
    private func point(
        in cell: WrappedCell,
        column: WrappedColumn,
        row: WrappedRow,
        table: WrappedTable,
        frame: NSRect,
        fraction: CGFloat = 0.5
    ) -> NSPoint {
        let line = cell.lines[0]
        return NSPoint(
            x: frame.minX + column.x + TableWrap.cellPaddingX + max(line.width, 2) * fraction,
            y: frame.minY + row.top + TableWrap.cellPaddingY + table.lineHeight * 0.5
        )
    }

    /// 在给定视图坐标处造一个鼠标按下 / 拖动事件。
    private func mouseEvent(
        _ type: NSEvent.EventType,
        at point: NSPoint,
        in textView: EditorTextView,
        window: NSWindow,
        clickCount: Int = 1
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: textView.convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: clickCount,
            pressure: 1
        ))
    }

    private func block(columns: Int, in text: String) throws -> TableBlock {
        try XCTUnwrap(
            TableLayout.blocks(in: text).first { $0.columnCount == columns },
            "前置条件：正文里要有 \(columns) 列表"
        )
    }

    // MARK: - 1. 兜底：多列撑开 + 横滚

    /// 20 列（20 × 48.2 = 964 pt > 561 pt）：正文列撑开、开横滚、自绘表宽 = 20 × 最小列宽。
    func testTooManyColumnsStretchColumnAndEnableHorizontalScroll() throws {
        let text = tableBody(columns: 20)
        let needed = 20 * minWidth
        XCTAssertGreaterThan(needed, cap, "前置条件：20 列的最小宽要超过 34 em")

        let editor = makeEditor(text)
        let textView = editor.textView

        XCTAssertEqual(textView.columnTextWidth, needed, accuracy: 1,
                       "20 列表要把正文列撑开到 20 × 最小列宽 = \(needed) pt")
        XCTAssertGreaterThan(textView.columnTextWidth, cap + 1, "撑开后必须比 34 em 宽")
        XCTAssertTrue(editor.scrollView.hasHorizontalScroller, "撑开之后超出可见宽，必须能横向滚")
        XCTAssertTrue(textView.isHorizontallyResizable)
        XCTAssertNotNil(textView.horizontalOverflowRect, "右侧还有内容时要有右缘渐隐提示")

        let table = try firstTable(in: textView)
        XCTAssertEqual(table.entry.table.columns.count, 20)
        XCTAssertEqual(table.entry.table.size.width, needed, accuracy: 1,
                       "自绘表宽应等于 20 × 最小列宽（每列都被压到下限）")
        XCTAssertEqual(table.frame.width, needed, accuracy: 1)
        // 横滚存在的意义：表比视口宽，不滚看不到右边。
        XCTAssertGreaterThan(table.frame.maxX - textView.textContainerOrigin.x, textView.viewportWidth)
    }

    /// 12 列（578.6 pt）：超过 34 em 就得撑开，但 947 宽的窗口还装得下 → 不该有横滚条。
    func testTwelveColumnsStretchWithoutScrollBar() throws {
        let text = tableBody(columns: 12)
        let needed = 12 * minWidth
        XCTAssertGreaterThan(needed, cap, "前置条件：12 列的最小宽要超过 34 em")

        let editor = makeEditor(text)
        let textView = editor.textView
        XCTAssertEqual(textView.columnTextWidth, needed, accuracy: 1, "12 列要把正文列撑到 578 pt")
        XCTAssertFalse(editor.scrollView.hasHorizontalScroller, "947 宽装得下 578 pt 的表，不该出横滚条")
        XCTAssertFalse(textView.isHorizontallyResizable)

        let table = try firstTable(in: textView)
        XCTAssertEqual(table.entry.table.size.width, needed, accuracy: 1)
    }

    /// 8 列（385.7 pt）：换行塞得下，不撑开 —— 记下真实阈值，别按「8 列就撑开」写断言。
    func testEightColumnsStillFitWithoutStretching() throws {
        let needed = 8 * minWidth
        XCTAssertLessThan(needed, cap, "前置条件：8 列的最小宽小于 34 em（实测 \(needed) pt）")

        let editor = makeEditor(tableBody(columns: 8))
        XCTAssertEqual(editor.textView.columnTextWidth, cap, accuracy: 1, "8 列不该撑开正文列")
        XCTAssertFalse(editor.scrollView.hasHorizontalScroller)
    }

    /// 4 列：不撑开、无横滚、列宽 561。
    func testFourColumnsKeepThirtyFourEm() throws {
        let editor = makeEditor(tableBody(columns: 4))
        let textView = editor.textView
        XCTAssertEqual(textView.columnTextWidth, 561, accuracy: 1)
        XCTAssertFalse(editor.scrollView.hasHorizontalScroller)
        XCTAssertFalse(textView.isHorizontallyResizable)
        XCTAssertNil(textView.horizontalOverflowRect, "没有横向溢出就不该画渐隐提示")
        let table = try firstTable(in: textView)
        XCTAssertEqual(table.entry.table.size.width, 561, accuracy: 1, "4 列表铺满正文列")
    }

    // MARK: - 2. `TableWrap.fittingWidth`（纯函数）

    func testFittingWidthReturnsAvailableWhenTableFits() throws {
        let text = tableBody(columns: 4)
        let blocks = TableLayout.blocks(in: text)
        XCTAssertFalse(blocks.isEmpty)
        XCTAssertEqual(
            TableWrap.fittingWidth(for: blocks, availableWidth: 561, cap: 561 * 2.5),
            561, accuracy: 0.01,
            "4 列装得下：原样返回可用宽，不撑开"
        )
    }

    func testFittingWidthAtExactThresholdDoesNotStretch() throws {
        // 10 列 × 最小宽：正好等于需要宽时不算「装不下」。
        let text = tableBody(columns: 10)
        let blocks = TableLayout.blocks(in: text)
        let needed = try XCTUnwrap(blocks.first).columnCount
        let exact = CGFloat(needed) * minWidth
        XCTAssertEqual(
            TableWrap.fittingWidth(for: blocks, availableWidth: exact, cap: 561 * 2.5),
            exact, accuracy: 0.01,
            "正好等于最小宽时不撑开"
        )
        XCTAssertEqual(
            TableWrap.fittingWidth(for: blocks, availableWidth: exact + 1, cap: 561 * 2.5),
            exact + 1, accuracy: 0.01,
            "略大于需要宽时也不撑开"
        )
    }

    func testFittingWidthStretchesSlightlyOverAvailable() throws {
        let text = tableBody(columns: 12)
        let blocks = TableLayout.blocks(in: text)
        let needed = 12 * minWidth
        XCTAssertGreaterThan(needed, 561)
        XCTAssertEqual(
            TableWrap.fittingWidth(for: blocks, availableWidth: 561, cap: 561 * 2.5),
            needed, accuracy: 0.01,
            "略超可用宽：撑开到需要的最小宽"
        )
    }

    func testFittingWidthStopsAtCap() throws {
        let text = tableBody(columns: 60)
        let blocks = TableLayout.blocks(in: text)
        let needed = 60 * minWidth
        let limit = 561 * 2.5
        XCTAssertGreaterThan(needed, limit, "前置条件：60 列远超上限")
        XCTAssertEqual(
            TableWrap.fittingWidth(for: blocks, availableWidth: 561, cap: limit),
            limit, accuracy: 0.01,
            "远超可用宽时停在 34 em × 2.5 的硬上限"
        )
    }

    func testFittingWidthWithoutTablesReturnsAvailable() {
        XCTAssertEqual(
            TableWrap.fittingWidth(for: [], availableWidth: 561, cap: 1402.5),
            561, accuracy: 0.01
        )
    }

    // MARK: - 3. 滚动后位置仍然正确

    /// 滚动后插入点与选区矩形跟着块顶一起平移，差值等于滚动量。
    ///
    /// `tableCaretRect` / `selectionRects` 给的是文档视图坐标（不随滚动变），所以分两条判据验：
    /// 1. 它们与块顶的相对位置在滚动前后不变（说明几何是「块顶 + 自绘偏移」实时算的）；
    /// 2. 换算到视口（减去 `clipView.bounds.origin.y`）之后，插入点、选区、块顶三者平移同一个量。
    func testCaretAndSelectionRectTrackScrolling() throws {
        let body = filler(4) + "\n\n" + interactBody + "\n\n" + filler(4)
        let editor = makeEditor(body, width: 947, height: 320)
        let textView = editor.textView
        let scrollView = editor.scrollView
        let table = try firstTable(in: textView)

        let row = table.entry.table.rows[1]
        let cell = row.cells[1]
        let caret = cell.sourceStart + max((cell.text as NSString).length / 2, 0)
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        textView.refreshTableCaretState()

        let caretRect = try XCTUnwrap(textView.tableCaretRect(at: caret), "表格里取不到插入点矩形")
        let selection = NSRange(location: row.cells[0].sourceStart, length: 6)
        let selectionRects = textView.tableSelectionRects(for: selection)
        try XCTSkipIf(selectionRects.isEmpty, "取不到选区块，下面无从比较")
        _ = try XCTUnwrap(selectionRects.first)
        let frame = try XCTUnwrap(textView.wrappedTableFrame(table.entry))

        // 插入点相对块顶的偏移（判据一：不随滚动变）。
        let caretOffsetInTable = caretRect.minY - frame.minY
        let selectionOffsetInTable = try XCTUnwrap(selectionRects.first).minY - frame.minY

        // 到视口坐标（判据二：滚动量在这里看得出来）。
        let clip = scrollView.contentView
        let originBefore = clip.bounds.origin.y
        let caretInClipBefore = caretRect.minY - originBefore
        let frameInClipBefore = frame.minY - originBefore

        let amount: CGFloat = 120
        XCTAssertGreaterThan(textView.frame.height, clip.bounds.height + amount,
                             "前置条件：内容要够长，能滚 \(amount) pt")
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: clip.bounds.origin.y + amount))
        scrollView.reflectScrolledClipView(clip)
        XCTAssertEqual(clip.bounds.origin.y, amount, accuracy: 0.5, "前置条件：视口真的滚了 \(amount) pt")
        textView.layoutSubtreeIfNeeded()
        textView.refreshTableCaretState()

        let caretAfter = try XCTUnwrap(textView.tableCaretRect(at: caret), "滚动之后取不到插入点矩形")
        let frameAfter = try XCTUnwrap(textView.wrappedTableFrame(table.entry))
        let selectionAfter = textView.tableSelectionRects(for: selection)
        XCTAssertEqual(selectionAfter.count, selectionRects.count, "滚动不该改变选区块数")

        XCTAssertEqual(caretAfter.minY - frameAfter.minY, caretOffsetInTable, accuracy: 0.01,
                       "滚动后插入点相对块顶的偏移变了：自绘几何没跟块顶一起算")
        let selectionAfterFirst = try XCTUnwrap(selectionAfter.first, "滚动后取不到选区块")
        XCTAssertEqual(selectionAfterFirst.minY - frameAfter.minY, selectionOffsetInTable, accuracy: 0.01,
                       "滚动后选区相对块顶的偏移变了")
        XCTAssertEqual(caretAfter, caretRect, "文档视图坐标不该随滚动变（变了说明混进了屏幕坐标）")

        let originAfter = clip.bounds.origin.y
        let caretInClipAfter = caretAfter.minY - originAfter
        let frameInClipAfter = frameAfter.minY - originAfter
        XCTAssertEqual(caretInClipBefore - caretInClipAfter, amount, accuracy: 0.5,
                       "换算到视口后，插入点应平移一个滚动量")
        XCTAssertEqual(frameInClipBefore - frameInClipAfter, amount, accuracy: 0.5,
                       "换算到视口后，块顶应平移同一个滚动量")
        // 插入点落在视口里，且与块顶的相对位置和滚动前一致（不是各自乱算）。
        XCTAssertEqual(
            (caretInClipBefore - frameInClipBefore), (caretInClipAfter - frameInClipAfter),
            accuracy: 0.01, "插入点与块顶相对位置在滚动前后应完全一致"
        )
        XCTAssertTrue(textView.visibleRect.insetBy(dx: 0, dy: -2).intersects(caretAfter),
                      "滚动后插入点应落在可见区内")
    }

    // MARK: - 4. 双击选词 / 三击选段

    func testDoubleClickSelectsWordInCell() throws {
        let editor = makeEditor(interactBody)
        let textView = editor.textView
        let table = try firstTable(in: textView)
        let row = table.entry.table.rows[1]
        let cell = row.cells[0]
        XCTAssertEqual(cell.text, "alpha beta", "前置条件：这一格是英文两个词")

        // 点在 "beta" 中间：x = 格左 + "alpha " 的宽 + beta 的一半。
        let line = cell.lines[0]
        let x = table.frame.minX + table.entry.table.columns[0].x + TableWrap.cellPaddingX
            + TableWrap.measure("alpha ", font: Theme.tableFont) + line.width * 0.02
        let halfLine = TableWrap.lineHeight(font: Theme.tableFont) * 0.5
        let point = NSPoint(
            x: x,
            y: table.frame.minY + row.top + TableWrap.cellPaddingY + halfLine
        )
        textView.mouseDown(with: try mouseEvent(.leftMouseDown, at: point, in: textView,
                                                window: editor.window, clickCount: 2))

        let selection = textView.selectedRange()
        let selected = (textView.string as NSString).substring(with: selection)
        XCTAssertEqual(selected, "beta", "双击应选中整个英文单词，实测《\(selected)》")
        XCTAssertEqual(selection.location, cell.sourceStart + 6)
        XCTAssertTrue(EditorTextView.contains(row.sourceRange, selection),
                      "选区要落在这一行的源码区间里（\(selection) ⊄ \(row.sourceRange)）")

        let rects = textView.tableSelectionRects(for: selection)
        XCTAssertEqual(rects.count, 1, "一行字应只画一块高亮")
        let only = try XCTUnwrap(rects.first, "没有高亮块可查")
        XCTAssertTrue(table.frame.contains(only), "高亮块跑出表格框架了：\(only) vs \(table.frame)")
    }

    /// 双击中文：把连成一串的汉字选中（不让标点跟着进来）。
    func testDoubleClickSelectsCJKRun() throws {
        let editor = makeEditor(interactBody)
        let textView = editor.textView
        let table = try firstTable(in: textView)
        let row = table.entry.table.rows[1]
        let cell = row.cells[1]
        XCTAssertEqual(cell.text, "进行中")
        let point = point(
            in: cell, column: table.entry.table.columns[1], row: row,
            table: table.entry.table, frame: table.frame, fraction: 0.5
        )
        textView.mouseDown(with: try mouseEvent(.leftMouseDown, at: point, in: textView,
                                                window: editor.window, clickCount: 2))
        let selected = (textView.string as NSString).substring(with: textView.selectedRange())
        XCTAssertEqual(selected, "进行中", "双击中文应选中整串汉字，实测《\(selected)》")
    }

    func testTripleClickSelectsWholeSourceRow() throws {
        let editor = makeEditor(interactBody)
        let textView = editor.textView
        let table = try firstTable(in: textView)
        let row = table.entry.table.rows[2]
        let cell = row.cells[0]
        let point = point(
            in: cell, column: table.entry.table.columns[0], row: row,
            table: table.entry.table, frame: table.frame, fraction: 0.5
        )
        textView.mouseDown(with: try mouseEvent(.leftMouseDown, at: point, in: textView,
                                                window: editor.window, clickCount: 3))

        let selection = textView.selectedRange()
        XCTAssertEqual(selection, row.sourceRange, "三击应选中这一行的整段源码")
        let selected = (textView.string as NSString).substring(with: selection)
        XCTAssertTrue(selected.contains("gamma delta"), "选中的应该是第 3 行源码，实测《\(selected)》")
        XCTAssertFalse(selected.hasSuffix("\n"), "行尾换行不该被选进来")

        let rects = textView.tableSelectionRects(for: selection)
        XCTAssertGreaterThanOrEqual(rects.count, 1)
        for rect in rects {
            XCTAssertTrue(table.frame.insetBy(dx: -2, dy: -2).contains(rect), "高亮块越界了：\(rect)")
        }
    }

    // MARK: - 5. 拖选跨格

    func testDragAcrossCellsSelectsSourceRange() throws {
        let editor = makeEditor(interactBody)
        let textView = editor.textView
        let table = try firstTable(in: textView)
        let row = table.entry.table.rows[1]
        let start = point(
            in: row.cells[0], column: table.entry.table.columns[0], row: row,
            table: table.entry.table, frame: table.frame, fraction: 0.9
        )
        let end = point(
            in: row.cells[2], column: table.entry.table.columns[2], row: row,
            table: table.entry.table, frame: table.frame, fraction: 0.9
        )

        textView.mouseDown(with: try mouseEvent(.leftMouseDown, at: start, in: textView,
                                                window: editor.window))
        textView.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: end, in: textView,
                                                   window: editor.window))

        let selection = textView.selectedRange()
        XCTAssertGreaterThan(selection.length, 0, "拖选之后应该有选区")
        XCTAssertGreaterThan(selection.location, row.cells[0].sourceStart - 1)
        XCTAssertGreaterThanOrEqual(
            selection.location + selection.length, row.cells[2].sourceStart,
            "拖到第 3 格，选区必须覆盖到第 3 格"
        )
        XCTAssertTrue(row.sourceRange.length > 0)
        let selected = (textView.string as NSString).substring(with: selection)
        XCTAssertTrue(selected.contains("|"), "跨格选区必然包含单元格之间的 pipe，实测《\(selected)》")

        let rects = textView.tableSelectionRects(for: selection)
        XCTAssertGreaterThanOrEqual(rects.count, 2, "跨格选区至少要两块高亮（每格一块）")
        for rect in rects {
            XCTAssertTrue(table.frame.insetBy(dx: -2, dy: -2).contains(rect),
                          "高亮块越界了：\(rect) vs \(table.frame)")
        }

        textView.mouseUp(with: try mouseEvent(.leftMouseUp, at: end, in: textView, window: editor.window))
    }

    // MARK: - 6. 复制

    func testCopyOfCrossCellSelectionPutsSourceOnPasteboard() throws {
        let editor = makeEditor(interactBody)
        let textView = editor.textView
        let table = try firstTable(in: textView)
        let row = table.entry.table.rows[1]
        let selection = NSRange(
            location: row.cells[0].sourceStart,
            length: row.cells[2].sourceStart + (row.cells[2].text as NSString).length
                - row.cells[0].sourceStart
        )
        // 复制走 AppKit 原生 `writeSelection(to:types:)`（与 `copy(_:)` 同一条通路），
        // 但写进本用例私有剪贴板：不读写用户通用剪贴板。
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        textView.setSelectedRange(selection)
        XCTAssertTrue(
            textView.writeSelection(to: pasteboard, types: textView.writablePasteboardTypes),
            "原生复制通路把选区写进私有剪贴板"
        )

        let copied = try XCTUnwrap(pasteboard.string(forType: .string), "剪贴板没有内容")
        XCTAssertFalse(copied.isEmpty)
        XCTAssertEqual(copied, (textView.string as NSString).substring(with: selection),
                       "复制出来的应是源码")
        XCTAssertTrue(copied.contains("|"), "跨格复制的源码要带 pipe，实测《\(copied)》")
    }

    // MARK: - 7. 表格里按 Enter / Tab / 退格

    func testEnterTabAndBackspaceInsideTableDoNotCrash() throws {
        let editor = makeEditor(interactBody)
        let textView = editor.textView
        let table = try firstTable(in: textView)
        let row = table.entry.table.rows[1]
        let cell = row.cells[0]

        // 回车：现有的行为是把表格拆成两段，这里只要求不崩、正文有变化。
        let beforeEnter = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: cell.sourceStart + 2, length: 0))
        textView.insertNewline(nil)
        let afterEnter = (textView.string as NSString).length
        XCTAssertEqual(afterEnter, beforeEnter + 1, "回车应插入一个换行（表格被拆成两段，既有行为）")
        editor.coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()

        // Tab：走行级缩进（`IndentCommand`），不新增键盘语义。
        var indentActions: [IndentCommand.Action] = []
        let originalIndent = textView.onIndentLine
        textView.onIndentLine = { action in
            indentActions.append(action)
            return originalIndent?(action) ?? false
        }
        let table2 = try firstTable(in: textView)
        let target = table2.entry.table.rows.last?.cells.first?.sourceStart ?? 0
        textView.setSelectedRange(NSRange(location: target, length: 0))
        textView.insertTab(nil)
        XCTAssertEqual(indentActions, [.indent], "Tab 必须走 `onIndentLine`（行级缩进）")
        XCTAssertFalse(textView.string.isEmpty)

        // 退格：删一个字，不崩。
        let beforeBackspace = (textView.string as NSString).length
        let caret = min(target + 2, beforeBackspace - 1)
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        textView.deleteBackward(nil)
        XCTAssertEqual((textView.string as NSString).length, beforeBackspace - 1,
                       "退格应删掉一个字符")
    }

    // MARK: - 8. 组字判据（纯函数）

    /// 组字中且选区落在块内 → 该块露源码；其余一律自绘。
    func testMarkedTextInsideTableRevealsSource() {
        let block = NSRange(location: 200, length: 80)
        XCTAssertTrue(
            EditorTextView.shouldRenderTableSource(
                block: block, caret: NSRange(location: 210, length: 0), markedText: true
            ),
            "组字中（拼音还没上屏）必须露源码，否则看不到自己在打什么"
        )
        XCTAssertTrue(
            EditorTextView.shouldRenderTableSource(
                block: block, caret: NSRange(location: 210, length: 4), markedText: true
            )
        )
        XCTAssertFalse(
            EditorTextView.shouldRenderTableSource(
                block: block, caret: NSRange(location: 210, length: 0), markedText: false
            ),
            "没在组字就该自绘"
        )
        XCTAssertFalse(
            EditorTextView.shouldRenderTableSource(
                block: block, caret: NSRange(location: 400, length: 0), markedText: true
            ),
            "组字在块外不影响这一块"
        )
    }

    // MARK: - 9. 网格线条数与表头分隔线

    func testGridLineCountsAndHeaderSeparator() throws {
        let text = tableBody(columns: 3, dataRows: 3)
        let tableBlock = try block(columns: 3, in: text)
        let laid = TableWrap.layout(block: tableBlock, in: text, availableWidth: 561)
        XCTAssertEqual(laid.rows.count, 4, "前置条件：表头 + 3 条数据行（分隔行不参与自绘）")

        // 横线：外框上边 + 每行底边 = 行数 + 1；表头分隔线就是表头底边那一条。
        XCTAssertEqual(laid.horizontalRuleYs.count, laid.rows.count + 1)
        XCTAssertEqual(laid.horizontalRuleYs.first, 0)
        XCTAssertEqual(laid.horizontalRuleYs.reduce(0, +),
                       laid.rows.reduce(0) { $0 + $1.top + $1.height }, accuracy: 0.01)
        let separator = try XCTUnwrap(laid.headerSeparatorY, "有表头时必须有表头分隔线")
        XCTAssertTrue(laid.horizontalRuleYs.contains { abs($0 - separator) < 0.01 },
                      "表头分隔线要落在横线集合里（不能只算不画）")
        // 那 6 pt 空档里只有这一条线：下一条在第一条数据行底部。
        let secondRow = try XCTUnwrap(laid.rows.dropFirst().first)
        let nextLine = try XCTUnwrap(laid.nextLineAfter(separator), "表头分隔线之后应当还有横线")
        XCTAssertEqual(nextLine, secondRow.top + secondRow.height, accuracy: 0.01)
        XCTAssertGreaterThan(try XCTUnwrap(nextLine) - separator, TableWrap.headerGap - 0.01)

        // 竖线：每列左缘 + 右外框 = 列数 + 1。
        XCTAssertEqual(laid.verticalRuleXs.count, laid.columns.count + 1)
        XCTAssertEqual(laid.verticalRuleXs.last, laid.size.width)
    }

    // MARK: - 10. 空单元格 / 单列表 / 单数据行

    func testEmptyCellsSingleColumnAndSingleDataRowHavePositiveHeight() throws {
        let text = """
        | 只有一列 |
        | --- |
        |  |
        | 甲 |
        """
        let tableBlock = try block(columns: 1, in: text)
        let laid = TableWrap.layout(block: tableBlock, in: text, availableWidth: 561)
        XCTAssertEqual(laid.rows.count, 3, "表头 + 空行 + 一行数据")
        XCTAssertEqual(laid.columns.count, 1)
        XCTAssertGreaterThan(laid.size.width, 0)
        XCTAssertGreaterThan(laid.size.height, 0)
        for (index, row) in laid.rows.enumerated() {
            XCTAssertGreaterThan(row.height, 0, "第 \(index + 1) 行高度必须为正")
            XCTAssertGreaterThan(row.cells.first?.lines.count ?? 0, 0, "空单元格也要占一视觉行")
        }
        let emptyRow = try XCTUnwrap(laid.rows.dropFirst().first)
        XCTAssertEqual(try XCTUnwrap(emptyRow.cells.first).text, "", "第二行第 1 格应是空单元格")
        XCTAssertEqual(laid.horizontalRuleYs.count, laid.rows.count + 1)
        XCTAssertEqual(laid.headerSeparatorY, laid.rows[0].top + laid.rows[0].height)
        // 空单元格里不该量出负宽度。
        for row in laid.rows {
            for cell in row.cells {
                for line in cell.lines {
                    XCTAssertGreaterThanOrEqual(line.width, 0)
                }
            }
        }
    }
}

private extension WrappedTable {
    /// 比 `y` 大的第一条横线。
    func nextLineAfter(_ y: CGFloat) -> CGFloat? {
        horizontalRuleYs.filter { $0 > y + 0.01 }.min()
    }
}
